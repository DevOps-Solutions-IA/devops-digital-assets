#!/usr/bin/env python3
"""Bounded loopback HTTP adapter for B16. No production listener or financial rules."""
import http.server
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import threading
import time
from observability import TEL, trace_id, span_id, elapsed
import urllib.parse

ROOT = Path(__file__).resolve().parents[1]
WORKER = ROOT / "target/release/institutional_api"
MESSAGES = {
    "INVALID_INPUT": ("Invalid request", "Solicitud inválida"),
    "UNAUTHENTICATED": ("Authentication required", "Autenticación requerida"),
    "FORBIDDEN": ("Access denied", "Acceso denegado"),
    "NOT_FOUND": ("Resource not found", "Recurso no encontrado"),
    "METHOD_NOT_ALLOWED": ("Method not allowed", "Método no permitido"),
    "CONFLICT": ("Idempotency or state conflict", "Conflicto de idempotencia o estado"),
    "POLICY_REJECTED": ("Policy rejected the request", "La política rechazó la solicitud"),
    "RATE_LIMIT": ("Request limit exceeded", "Límite de solicitudes excedido"),
    "UNAVAILABLE": ("Service unavailable", "Servicio no disponible"),
    "PAYLOAD_TOO_LARGE": ("Payload too large", "Contenido demasiado grande"),
}
ROUTES = [
    ("GET", r"/v1/health", "health"),
    ("GET", r"/v1/live", "live"),
    ("POST", r"/v1/quotes", "requestQuote"),
    ("GET", r"/v1/quotes/([A-Za-z0-9_-]{1,128})", "getQuote"),
    ("POST", r"/v1/quotes/([A-Za-z0-9_-]{1,128})/accept", "acceptQuote"),
    ("POST", r"/v1/quotes/([A-Za-z0-9_-]{1,128})/approve", "approveQuote"),
    ("GET", r"/v1/orders/([0-9]{1,19})", "getOrder"),
    ("POST", r"/v1/orders/([0-9]{1,19})/cancel", "cancelOrder"),
    ("GET", r"/v1/order-events", "orderEvents"),
    ("POST", r"/v1/webhooks/bank", "bankWebhook"),
]
def unique(pairs):
    value = {}
    for k, v in pairs:
        if k in value:
            raise ValueError("duplicate JSON member")
        value[k] = v
    return value
def bad_constant(_):
    raise ValueError("non-finite JSON")
class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "DDA-LAB"
    sys_version = ""
    def setup(self):
        self.started=time.monotonic_ns()
        self.trace=trace_id()
        self.span=span_id()
        self.operation="unclassified"
        self.logged=False
        self.request.settimeout(3)
        super().setup()
        # Absolute framing deadline, independent of per-read inactivity timeout.
        self.framing_timer=threading.Timer(5,self.expire_framing)
        self.framing_timer.daemon=True
        self.framing_timer.start()
    def expire_framing(self):
        try:self.request.shutdown(socket.SHUT_RDWR)
        except OSError:pass
    def finish(self):
        self.framing_timer.cancel()
        try:super().finish()
        finally:
            if not self.logged:
                TEL.event(self.operation,"http",self.trace,self.span,None,elapsed(self.started),"rejected")
    def log_message(self, *_):
        pass
    def handle_expect_100(self):
        self.reply(400, {"code":"INVALID_INPUT"})
        return False
    def reply(self, status, value):
        self.framing_timer.cancel()
        self.close_connection = True
        if not self.logged:
            self.logged=True
            TEL.event(self.operation,"http",self.trace,self.span,None,elapsed(self.started),
                      "error" if status>=500 else ("denied" if status in (401,403,429) else ("rejected" if status>=400 else "ok")),status)
        if status >= 400:
            code = value.get("code","UNAVAILABLE")
            lang = "es" if getattr(self,"headers",{}).get("Accept-Language","").lower().startswith("es") else "en"
            value = {"code":code, "message":MESSAGES.get(code,MESSAGES["UNAVAILABLE"])[lang=="es"],"language":lang}
        payload=json.dumps(value,separators=(",",":"),ensure_ascii=False,allow_nan=False).encode()
        self.send_response(status)
        self.send_header("Content-Type","application/json; charset=utf-8")
        self.send_header("Content-Length",str(len(payload)))
        self.send_header("Cache-Control","no-store")
        self.send_header("X-Request-ID",self.trace)
        self.send_header("Connection","close")
        if status==401:self.send_header("WWW-Authenticate","Bearer")
        if status==429:self.send_header("Retry-After","60")
        self.end_headers()
        if getattr(self,"command",None)!="HEAD": self.wfile.write(payload)
    def send_error(self, code, message=None, explain=None):
        if code not in (400,404,405,413): code=400
        self.reply(code,{"code":{400:"INVALID_INPUT",404:"NOT_FOUND",405:"METHOD_NOT_ALLOWED",413:"PAYLOAD_TOO_LARGE"}[code]})
    def single(self, k):
        values=self.headers.get_all(k,[])
        if len(values)>1 or any("\r" in v or "\n" in v for v in values): raise ValueError("header")
        return values[0] if values else None
    def dispatch(self):
        try:
            if self.request_version!="HTTP/1.1" or self.single("Host")!=f"127.0.0.1:{self.server.server_port}" or self.single("Transfer-Encoding") is not None or self.single("Expect") is not None or self.single("Origin") is not None:
                raise ValueError("framing")
            if sum(len(k)+len(v) for k,v in self.headers.items())>8192 or len(self.path)>512: raise ValueError("bounds")
            path, sep, query=self.path.partition("?")
            matches=[(m,re.fullmatch(p,path),op) for m,p,op in ROUTES if re.fullmatch(p,path)]
            if not matches:return self.reply(404,{"code":"NOT_FOUND"})
            found=next(((x,op) for m,x,op in matches if m==self.command),None)
            if found is None:return self.reply(405,{"code":"METHOD_NOT_ALLOWED"})
            match,op=found
            self.operation=op
            length=self.single("Content-Length")
            if length is not None and not re.fullmatch(r"0|[1-9][0-9]{0,5}",length):raise ValueError("length")
            n=int(length or "0")
            if n>16384:return self.reply(413,{"code":"PAYLOAD_TOO_LARGE"})
            b={}
            if self.command=="POST":
                if not n or self.single("Content-Type")!="application/json":raise ValueError("content")
                raw=self.rfile.read(n)
                if len(raw)!=n:raise ValueError("incomplete")
                b=json.loads(raw.decode("utf-8"),object_pairs_hook=unique,parse_constant=bad_constant)
                if not isinstance(b,dict):raise ValueError("object")
            elif n:raise ValueError("body")
            if op=="orderEvents":
                q=urllib.parse.parse_qs(query,strict_parsing=True,max_num_fields=2)
                if set(q)!={"after_id","limit"} or any(len(v)!=1 for v in q.values()) or not re.fullmatch("[0-9]{1,3}",q["limit"][0]):raise ValueError("cursor")
                b={"after_id":q["after_id"][0],"limit":int(q["limit"][0])}
            elif sep:raise ValueError("query")
            self.framing_timer.cancel()
            if op=="live":return self.reply(200,{"status":"alive","mode":"LAB_ONLY","real_funds":False})
            auth=self.single("Authorization")
            token=auth[7:] if auth and auth.startswith("Bearer ") else None
            idem=self.single("Idempotency-Key")
            req={"operation":op,"token":token,"idempotency_key":idem,"resource":match.group(1) if match.groups() else None,"body":b}
            worker_span=span_id()
            started=time.monotonic_ns()
            outcome="error"
            try:
                cmd=subprocess.run([str(WORKER)],input=json.dumps(req,allow_nan=False,separators=(",",":")).encode(),capture_output=True,timeout=12,check=True,env={"DDA_API_SOCKET":os.environ["DDA_API_SOCKET"],"DDA_API_PGPORT":os.environ["DDA_API_PGPORT"],"DDA_TELEMETRY":"1"})
                if not TEL.worker_records(cmd.stderr,op,self.trace,worker_span):raise OSError("worker telemetry")
                response=json.loads(cmd.stdout)
                status=response["status"]
                if type(status) is not int or not 200<=status<=599 or not isinstance(response["body"],dict):raise OSError("worker response")
                outcome="error" if status>=500 else ("denied" if status in (401,403,429) else ("rejected" if status>=400 else "ok"))
            except (ValueError,KeyError,TypeError) as exc:
                raise OSError("invalid worker response") from exc
            finally:TEL.event(op,"worker",self.trace,worker_span,self.span,elapsed(started),outcome)
            self.reply(status,response["body"])
        except (ValueError,UnicodeError,RecursionError,KeyError,TypeError):
            self.reply(400,{"code":"INVALID_INPUT"})
        except (OSError,subprocess.SubprocessError):
            try:self.reply(503,{"code":"UNAVAILABLE"})
            except OSError:pass
    do_GET=dispatch
    do_POST=dispatch
    do_HEAD=dispatch
    do_PUT=dispatch
    do_PATCH=dispatch
    do_DELETE=dispatch
    do_OPTIONS=dispatch
class Server(http.server.ThreadingHTTPServer):
    daemon_threads=True
    request_queue_size=16
    slots=threading.BoundedSemaphore(8)
    def process_request(self, request, address):
        if not self.slots.acquire(blocking=False):
            try:
                trace=trace_id()
                TEL.event("saturated","http",trace,span_id(),None,0,"error",503)
                body=b'{"code":"UNAVAILABLE","message":"Service unavailable","language":"en"}'
                request.settimeout(.3)
                request.sendall(b"HTTP/1.1 503 Service Unavailable\r\nX-Request-ID: "+trace.encode()+b"\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: "+str(len(body)).encode()+b"\r\n\r\n"+body)
            except OSError:pass
            finally:self.shutdown_request(request)
            return
        try:super().process_request(request,address)
        except BaseException:
            self.slots.release()
            raise
    def process_request_thread(self,*args):
        TEL.activity(1)
        try:super().process_request_thread(*args)
        finally:
            TEL.activity(-1)
            self.slots.release()
    def service_actions(self):
        TEL.publish()
    def handle_error(self,*_):
        pass
if __name__=="__main__":
    if not WORKER.is_file():raise SystemExit("release worker required")
    port=int(os.environ.get("DDA_API_PORT","55492"))
    if not 1024<=port<=65535:raise SystemExit("invalid local port")
    TEL.configure(os.environ["DDA_API_SOCKET"],ROOT/"target")
    with Server(("127.0.0.1",port),Handler) as server:server.serve_forever()

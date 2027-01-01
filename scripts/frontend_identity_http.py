#!/usr/bin/env python3
"""Local-only identity, client reads and scoped laboratory quotes BFF. Secrets remain in private pipes."""
import http.server
import json
import os
from pathlib import Path
import re
import secrets
import select
import subprocess
import threading
import time
import urllib.parse
import urllib.request

ROOT=Path(__file__).resolve().parents[1]
WORKER=ROOT/"target/release/frontend_identity"
QUOTE_WORKER=ROOT/"target/release/portal_quote"
WALLET_WORKER=ROOT/"target/release/portal_wallet"
WALLET_PATH=re.compile(r"/portal-api/client/wallets/([A-Za-z0-9_-]{1,128})/(challenge|proof|revoke)")
FUNDING_PATH=re.compile(r"/portal-api/client/orders/([1-9][0-9]{0,18})/funding")
ORDER_WALLET_PATH=re.compile(r"/portal-api/client/orders/([1-9][0-9]{0,18})/wallet/(challenge|proof)")
REGISTRATION_CLIENT="/portal-api/client/wallet-registrations"
REGISTRATION_ADMIN="/portal-api/admin/wallet-registrations"
REGISTRATION_PATH=re.compile(r"/portal-api/client/wallet-registrations/([A-Za-z0-9_-]{1,128})/(challenge|proof)")
REGISTRATION_DECISION=re.compile(r"/portal-api/admin/wallet-registrations/([A-Za-z0-9_-]{1,128})/decision")
NATIVE_CLIENT="/portal-api/client/native-wallets"
NATIVE_ADMIN="/portal-api/admin/native-wallets"
NATIVE_AUDIT="/portal-api/admin/native-wallets/historical-audit"
NATIVE_PATH=re.compile(r"/portal-api/client/native-wallets/([A-Za-z0-9_-]{1,128})/(challenge|proof|renew|reattest)")
NATIVE_DECISION=re.compile(r"/portal-api/admin/native-wallets/([A-Za-z0-9_-]{1,128})/(decision|revoke)")
DOCUMENT_PATH=re.compile(r"/portal-api/client/documents/([1-9][0-9]{0,18})/(INVOICE_LAB|CREDIT_LAB)")
HISTORY_PATH=re.compile(r"/portal-api/client/orders/([1-9][0-9]{0,18})/history")
QUOTE_ID=re.compile(r"[A-Za-z0-9_-]{1,128}")
QUOTE_PATH=re.compile(r"/portal-api/client/quotes/([A-Za-z0-9_-]{1,128})(?:/(accept|approve))?")
ISSUER="http://127.0.0.1:55486"
CALLBACK="http://127.0.0.1:55487/callback"
WEB="http://127.0.0.1:55502"
CLIENT="dda-local-client"
COOKIE="dda_web"
LOGIN="dda_login"
VALUE=re.compile(r"[A-Za-z0-9_-]{43}")
PENDING={}
LOCK=threading.Lock()
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs): return None
OPENER=urllib.request.build_opener(urllib.request.ProxyHandler({}),NoRedirect())
def parse_json(raw):
    def unique(pairs):
        d={}
        for k,v in pairs:
            if k in d:raise ValueError("duplicate")
            d[k]=v
        return d
    return json.loads(raw,object_pairs_hook=unique)
def worker_env():
    return {k:os.environ[k] for k in ("DDA_WEB_SOCKET","DDA_WEB_PGPORT","DDA_PIN")}
def terminate(p):
    if p.poll() is None:p.kill()
    p.wait(timeout=3)
    for f in (p.stdin,p.stdout):
        if f:f.close()
def send(p,obj):
    p.stdin.write(json.dumps(obj,separators=(",",":")).encode()+b"\n")
    p.stdin.flush()
def response(p):
    if not select.select([p.stdout],[],[],9)[0]:raise TimeoutError()
    line=p.stdout.readline(16385)
    if not line or len(line)>16384:raise ValueError("worker output")
    value=parse_json(line)
    if not isinstance(value,dict):raise OSError("invalid worker output")
    if value.get("error")=="DENIED":raise PermissionError()
    if "error" in value:raise OSError("identity backend unavailable")
    return value
def begin(tenant):
    p=subprocess.Popen([str(WORKER)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env=worker_env())
    try:
        send(p,{"action":"begin","tenant":tenant})
        a=response(p)
        if set(a)!={"state","nonce","verifier","challenge"} or not all(isinstance(v,str) and VALUE.fullmatch(v) for v in a.values()):raise ValueError("attempt")
        return p,a
    except Exception:
        terminate(p)
        raise
def one(action,handle,fields=None):
    p=subprocess.Popen([str(WORKER)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env=worker_env())
    try:
        send(p,{"action":action,"handle":handle,**(fields or {})})
        return response(p)
    except PermissionError as exc:raise OSError("web session database unavailable") from exc
    finally:terminate(p)
def quote_worker(operation,handle,resource=None,key=None,data=None,worker=QUOTE_WORKER):
    # One bounded private pipe; the browser cannot choose operation or pass a token.
    env={"DDA_API_SOCKET":os.environ["DDA_WEB_SOCKET"],"DDA_API_PGPORT":os.environ["DDA_WEB_PGPORT"]}
    wire=json.dumps({"operation":operation,"handle":handle,"resource":resource,"idempotency_key":key,"body":data if data is not None else {}},separators=(",",":")).encode()
    out=subprocess.run([str(worker)],input=wire,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env=env,timeout=16,check=True).stdout
    if not 0<len(out)<=32768:raise OSError("quote response")
    try:r=parse_json(out)
    except (ValueError,UnicodeError) as exc:raise OSError("quote response") from exc
    if not isinstance(r,dict) or set(r)!={"status","body"} or type(r["status"]) is not int or r["status"] not in (200,201,400,401,403,409,422,429,503) or not isinstance(r["body"],dict):
        raise OSError("quote response")
    return r
def request_json(path,form=None):
    assert path in ("/.well-known/openid-configuration","/jwks","/token")
    body=urllib.parse.urlencode(form).encode() if form is not None else None
    req=urllib.request.Request(ISSUER+path,data=body,headers={"Content-Type":"application/x-www-form-urlencoded"} if body else {})
    with OPENER.open(req,timeout=4) as r:
        if r.status!=200:raise PermissionError()
        raw=r.read(32769)
        if len(raw)>32768:raise ValueError("issuer response")
        return parse_json(raw)
def exchange(code,verifier):
    d=request_json("/.well-known/openid-configuration")
    if any(d.get(k)!=v for k,v in {"issuer":ISSUER,"authorization_endpoint":ISSUER+"/auth","token_endpoint":ISSUER+"/token","jwks_uri":ISSUER+"/jwks"}.items()) or "S256" not in d.get("code_challenge_methods_supported",[]):raise ValueError("discovery")
    pin=parse_json(Path(os.environ["DDA_PIN"]).read_bytes())
    keys=request_json("/jwks")["keys"]
    if sum(1 for k in keys if k.get("kty")=="RSA" and all(k.get(n)==pin[n] for n in ("kid","n","e")))!=1:raise ValueError("pin")
    r=request_json("/token",{"grant_type":"authorization_code","client_id":CLIENT,"redirect_uri":CALLBACK,"code":code,"code_verifier":verifier})
    t=r.get("id_token")
    if not isinstance(t,str) or not 1<=len(t)<=8192:raise ValueError("id token")
    return t
def prune():
    now=time.monotonic()
    stale=[k for k,v in PENDING.items() if v[0]<=now]
    for k in stale:terminate(PENDING.pop(k)[1])
def cookie(name,value,path,age):
    # Loopback HTTP lab only. Production requires TLS, Secure and dedicated issuer origin.
    return f"{name}={value}; Path={path}; Max-Age={age}; HttpOnly; SameSite=Lax"
class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version="HTTP/1.1"
    def setup(self):
        super().setup();self.connection.settimeout(5)
    def log_message(self,*_):pass
    def single(self,k):
        a=self.headers.get_all(k,[])
        if len(a)>1:raise ValueError("duplicate header")
        return a[0] if a else None
    def read_cookie(self,name):
        raw=self.single("Cookie") or ""
        vals=[v.strip().partition("=")[2] for v in raw.split(";") if v.strip().partition("=")[0]==name]
        if len(vals)>1 or (vals and not VALUE.fullmatch(vals[0])):raise ValueError("cookie")
        return vals[0] if vals else None
    def reply(self,status,obj=None,location=None,cookies=()):
        payload=json.dumps(obj,separators=(",",":")).encode() if obj is not None else b""
        self.close_connection=True
        self.send_response(status);self.send_header("Content-Length",str(len(payload)))
        self.send_header("Content-Type","application/json");self.send_header("Cache-Control","no-store")
        self.send_header("X-Content-Type-Options","nosniff");self.send_header("Referrer-Policy","no-referrer")
        self.send_header("Content-Security-Policy","default-src 'none'; frame-ancestors 'none'")
        self.send_header("Connection","close")
        if location:self.send_header("Location",location)
        for c in cookies:self.send_header("Set-Cookie",c)
        self.end_headers()
        if payload:self.wfile.write(payload)
    def quote_reply(self,operation,resource=None,key=None,data=None):
        if self.single("Authorization") is not None:return self.reply(400,{"code":"INVALID_INPUT"})
        handle=self.read_cookie(COOKIE)
        if not handle:return self.reply(401,{"code":"UNAUTHENTICATED"})
        result=quote_worker(operation,handle,resource,key,data)
        return self.capability_reply(handle,result)
    def wallet_reply(self,operation,resource=None,data=None):
        if self.single("Authorization") is not None or self.single("Idempotency-Key") is not None:return self.reply(400,{"code":"INVALID_INPUT"})
        handle=self.read_cookie(COOKIE)
        if not handle:return self.reply(401,{"code":"UNAUTHENTICATED"})
        result=quote_worker(operation,handle,resource,data=data,worker=WALLET_WORKER)
        return self.capability_reply(handle,result)
    def capability_reply(self,handle,result):
        # Capability workers must not destroy a still-valid identity session.
        # Clear the cookie only when the identity broker confirms the handle is gone.
        if result["status"]!=401:
            return self.reply(result["status"],result["body"])
        try:
            context=one("context",handle).get("context")
        except OSError:
            return self.reply(503,{"code":"UNAVAILABLE"})
        if context is None:
            return self.reply(401,{"code":"UNAUTHENTICATED"},cookies=[cookie(COOKIE,"","/portal-api",0)])
        return self.reply(503,{"code":"UNAVAILABLE"})
    def dispatch(self):
        try:
            if self.single("Host")!="127.0.0.1:55487" or self.request_version!="HTTP/1.1" or self.single("Transfer-Encoding") or self.single("Expect") or len(self.path)>2048:raise ValueError("framing")
            if sum(len(k)+len(v) for k,v in self.headers.items())>8192:raise ValueError("headers")
            u=urllib.parse.urlsplit(self.path)
            if u.scheme or u.netloc or u.fragment:raise ValueError("path")
            if self.command=="POST":
                if self.single("Origin")!=WEB or self.single("Content-Type")!="application/json":return self.reply(403,{"code":"FORBIDDEN"})
                n=self.single("Content-Length")
                if n is None or not re.fullmatch(r"[1-9][0-9]{0,3}",n) or int(n)>1024:raise ValueError("length")
                data=parse_json(self.rfile.read(int(n)))
                if not isinstance(data,dict) or u.query:raise ValueError("body")
                if u.path==REGISTRATION_CLIENT or REGISTRATION_PATH.fullmatch(u.path) or REGISTRATION_DECISION.fullmatch(u.path):
                    if self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                    if u.path==REGISTRATION_CLIENT:return self.wallet_reply("registrationSubmit",data=data)
                    if REGISTRATION_DECISION.fullmatch(u.path):return self.wallet_reply("registrationDecide",REGISTRATION_DECISION.fullmatch(u.path).group(1),data)
                    wallet,action=REGISTRATION_PATH.fullmatch(u.path).groups()
                    return self.wallet_reply({"challenge":"registrationChallenge","proof":"registrationProof"}[action],wallet,data)
                if u.path==NATIVE_CLIENT or NATIVE_PATH.fullmatch(u.path) or NATIVE_DECISION.fullmatch(u.path) or u.path==NATIVE_AUDIT:
                    if self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                    if u.path==NATIVE_AUDIT:
                        if data:raise ValueError("audit")
                        return self.wallet_reply("nativeHistoricalAuditRecord",data=data)
                    if u.path==NATIVE_CLIENT:return self.wallet_reply("nativeSubmit",data=data)
                    if NATIVE_DECISION.fullmatch(u.path):
                        wallet,action=NATIVE_DECISION.fullmatch(u.path).groups()
                        return self.wallet_reply("nativeDecide" if action=="decision" else "nativeRevoke",wallet,data)
                    wallet,action=NATIVE_PATH.fullmatch(u.path).groups()
                    return self.wallet_reply({"challenge":"nativeChallenge","proof":"nativeProof","renew":"nativeRenew","reattest":"nativeReattest"}[action],wallet,data)
                if ORDER_WALLET_PATH.fullmatch(u.path):
                    if self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                    order,action=ORDER_WALLET_PATH.fullmatch(u.path).groups()
                    return self.wallet_reply({"challenge":"orderWalletChallenge","proof":"orderWalletProof"}[action],order,data)
                if WALLET_PATH.fullmatch(u.path):
                    if self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                    wallet,action=WALLET_PATH.fullmatch(u.path).groups()
                    return self.wallet_reply({"challenge":"walletChallenge","proof":"walletProof","revoke":"walletRevoke"}[action],wallet,data)
                if u.path=="/portal-api/client/quotes" or QUOTE_PATH.fullmatch(u.path):
                    if self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                    key=self.single("Idempotency-Key")
                    if u.path=="/portal-api/client/quotes":
                        if not key or not QUOTE_ID.fullmatch(key):raise ValueError("idempotency")
                        return self.quote_reply("requestQuote",key=key,data=data)
                    match=QUOTE_PATH.fullmatch(u.path)
                    resource,action=match.groups()
                    if action=="accept":
                        if key is not None:raise ValueError("unexpected key")
                        return self.quote_reply("acceptQuote",resource=resource,data=data)
                    if action=="approve":
                        if not key or not QUOTE_ID.fullmatch(key):raise ValueError("idempotency")
                        return self.quote_reply("approveQuote",resource=resource,key=key,data=data)
                    return self.reply(405,{"code":"METHOD_NOT_ALLOWED"})
                if u.path=="/portal-api/login":
                    if set(data)!={"tenant","locale"} or not isinstance(data["tenant"],str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}",data["tenant"]) or data["locale"] not in ("es","en"):raise ValueError("login")
                    # Refuse replacing an active session; switch organization only after logout.
                    current=self.read_cookie(COOKIE)
                    if current and one("context",current).get("context") is not None:return self.reply(409,{"code":"LOGOUT_FIRST"})
                    old=self.read_cookie(LOGIN)
                    login=secrets.token_urlsafe(32)
                    with LOCK:
                        prune()
                        if old in PENDING:terminate(PENDING.pop(old)[1])
                        if len(PENDING)>=16:return self.reply(429,{"code":"RATE_LIMIT"})
                        p,a=begin(data["tenant"])
                        PENDING[login]=(time.monotonic()+300,p,a,data["locale"])
                    params={"client_id":CLIENT,"redirect_uri":CALLBACK,"response_type":"code","scope":"openid","state":a["state"],"nonce":a["nonce"],"code_challenge":a["challenge"],"code_challenge_method":"S256","prompt":"login","ui_locales":data["locale"]}
                    return self.reply(200,{"authorization_url":ISSUER+"/auth?"+urllib.parse.urlencode(params)},cookies=[cookie(LOGIN,login,"/callback",300)])
                if u.path=="/portal-api/logout" and not data:
                    handle=self.read_cookie(COOKIE)
                    if handle:one("logout",handle)
                    return self.reply(200,{"logged_out":True},cookies=[cookie(COOKIE,"","/portal-api",0)])
                return self.reply(404,{"code":"NOT_FOUND"})
            if self.command!="GET" or self.single("Content-Length") not in (None,"0"):return self.reply(405,{"code":"METHOD_NOT_ALLOWED"})
            if u.path=="/callback":
                # Callback must be tied to private HttpOnly nonce and one-use server-side PKCE attempt.
                login=self.read_cookie(LOGIN)
                with LOCK:
                    prune();entry=PENDING.pop(login,None)
                if entry is None:return self.reply(403,{"code":"FORBIDDEN"})
                _,p,a,locale=entry
                try:
                    q=urllib.parse.parse_qs(u.query,strict_parsing=True,max_num_fields=4)
                    if set(q) not in ({"code","state"},{"code","state","iss"}) or any(len(v)!=1 for v in q.values()) or q["state"][0]!=a["state"] or q.get("iss",[ISSUER])!=[ISSUER]:raise ValueError("callback")
                    code=q["code"][0]
                    if not re.fullmatch(r"[A-Za-z0-9_-]{16,256}",code):raise ValueError("code")
                    t=exchange(code,a["verifier"])
                    handle=secrets.token_urlsafe(32)
                    send(p,{"state":a["state"],"token":t,"handle":handle})
                    if response(p)!={"bound":True}:raise PermissionError()
                    return self.reply(303,location=WEB+"/"+locale+"/workspace",cookies=[cookie(LOGIN,"","/callback",0),cookie(COOKIE,handle,"/portal-api",300)])
                except Exception:
                    return self.reply(303,location=WEB+"/"+locale+"/login?failed=1",cookies=[cookie(LOGIN,"","/callback",0)])
                finally:terminate(p)
            if u.path==NATIVE_AUDIT:
                if self.single("Origin") not in (None,WEB) or self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                if u.query:raise ValueError("query")
                return self.wallet_reply("nativeHistoricalAudit")
            if u.path in (NATIVE_CLIENT,NATIVE_ADMIN):
                if self.single("Origin") not in (None,WEB) or self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                q=urllib.parse.parse_qs(u.query,strict_parsing=True,max_num_fields=2,keep_blank_values=True)
                if set(q)!={"after","limit"} or any(len(v)!=1 for v in q.values()):raise ValueError("page")
                after,limit=q["after"][0],q["limit"][0]
                if (after and not QUOTE_ID.fullmatch(after)) or not re.fullmatch(r"[1-9]|1[0-9]|20",limit):raise ValueError("page")
                return self.wallet_reply("nativeReviewPage" if u.path==NATIVE_ADMIN else "nativePage",data={"after":after,"limit":int(limit)})
            if u.path in (REGISTRATION_CLIENT,REGISTRATION_ADMIN):
                if self.single("Origin") not in (None,WEB) or self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                q=urllib.parse.parse_qs(u.query,strict_parsing=True,max_num_fields=2,keep_blank_values=True)
                if set(q)!={"after","limit"} or any(len(v)!=1 for v in q.values()):raise ValueError("page")
                after,limit=q["after"][0],q["limit"][0]
                if (after and not QUOTE_ID.fullmatch(after)) or not re.fullmatch(r"[1-9]|1[0-9]|20",limit):raise ValueError("page")
                return self.wallet_reply("registrationReviewPage" if u.path==REGISTRATION_ADMIN else "registrationPage",data={"after":after,"limit":int(limit)})
            if u.path=="/portal-api/client/wallets" or FUNDING_PATH.fullmatch(u.path):
                if self.single("Origin") not in (None,WEB) or self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                if u.path=="/portal-api/client/wallets":
                    q=urllib.parse.parse_qs(u.query,strict_parsing=True,max_num_fields=2,keep_blank_values=True)
                    if set(q)!={"after","limit"} or any(len(v)!=1 for v in q.values()):raise ValueError("page")
                    after,limit=q["after"][0],q["limit"][0]
                    if (after and not QUOTE_ID.fullmatch(after)) or not re.fullmatch(r"[1-9]|1[0-9]|20",limit):raise ValueError("page")
                    return self.wallet_reply("walletPage",data={"after":after,"limit":int(limit)})
                if u.query:raise ValueError("query")
                return self.wallet_reply("fundingInstruction",FUNDING_PATH.fullmatch(u.path).group(1))
            if u.path in ("/portal-api/client/quotes","/portal-api/client/quote-options") or QUOTE_PATH.fullmatch(u.path):
                if self.single("Origin") not in (None,WEB) or self.single("Sec-Fetch-Site") not in (None,"same-origin"):return self.reply(403,{"code":"FORBIDDEN"})
                if self.single("Idempotency-Key") is not None:raise ValueError("unexpected key")
                if u.path=="/portal-api/client/quotes":
                    q=urllib.parse.parse_qs(u.query,strict_parsing=True,max_num_fields=2,keep_blank_values=True)
                    if set(q)!={"before","limit"} or any(len(v)!=1 for v in q.values()):raise ValueError("page")
                    before,limit=q["before"][0],q["limit"][0]
                    if (before and not QUOTE_ID.fullmatch(before)) or not re.fullmatch(r"[1-9]|1[0-9]|20",limit):raise ValueError("page")
                    return self.quote_reply("listQuotes",data={"before":before,"limit":int(limit)})
                if u.query:raise ValueError("query")
                if u.path=="/portal-api/client/quote-options":return self.quote_reply("quoteOptions")
                resource,action=QUOTE_PATH.fullmatch(u.path).groups()
                if action is not None:return self.reply(405,{"code":"METHOD_NOT_ALLOWED"})
                return self.quote_reply("getQuote",resource=resource)
            if u.path in ("/portal-api/client/overview","/portal-api/client/orders","/portal-api/client/documents") or DOCUMENT_PATH.fullmatch(u.path) or HISTORY_PATH.fullmatch(u.path):
                if self.single("Origin") not in (None,WEB) or self.single("Sec-Fetch-Site") == "cross-site":
                    return self.reply(403,{"code":"FORBIDDEN"})
                fields={}
                action="portal_overview"
                if u.path.endswith("/orders"):
                    q=urllib.parse.parse_qs(u.query,strict_parsing=True,max_num_fields=2,keep_blank_values=True)
                    if set(q)!={"before","limit"} or any(len(v)!=1 for v in q.values()):raise ValueError("page")
                    before,limit=q["before"][0],q["limit"][0]
                    if not re.fullmatch(r"0|[1-9][0-9]{0,18}",before) or int(before)>9223372036854775807 or not re.fullmatch(r"[1-9]|1[0-9]|20",limit):raise ValueError("page")
                    fields={"before":before,"limit":int(limit)}
                    action="portal_orders"
                elif u.path=="/portal-api/client/documents":
                    q=urllib.parse.parse_qs(u.query,strict_parsing=True,max_num_fields=2,keep_blank_values=True)
                    if set(q)!={"before","limit"} or any(len(v)!=1 for v in q.values()):raise ValueError("page")
                    before,limit=q["before"][0],q["limit"][0]
                    if (before and not re.fullmatch(r"[1-9][0-9]{0,18}:(INVOICE_LAB|CREDIT_LAB)",before)) or not re.fullmatch(r"[1-9]|1[0-9]|20",limit):raise ValueError("page")
                    fields={"before":before,"limit":int(limit)}
                    action="portal_documents"
                elif DOCUMENT_PATH.fullmatch(u.path):
                    if u.query:raise ValueError("query")
                    order,kind=DOCUMENT_PATH.fullmatch(u.path).groups()
                    if int(order)>9223372036854775807:raise ValueError("order")
                    fields={"order":order,"kind":kind}
                    action="portal_document"
                elif HISTORY_PATH.fullmatch(u.path):
                    if u.query:raise ValueError("query")
                    order=HISTORY_PATH.fullmatch(u.path).group(1)
                    if int(order)>9223372036854775807:raise ValueError("order")
                    fields={"order":order}
                    action="portal_order_history"
                elif u.query:raise ValueError("query")
                handle=self.read_cookie(COOKIE)
                if not handle:return self.reply(401,{"code":"UNAUTHENTICATED"})
                result=one(action,handle,fields)
                status=result.get("status")
                allowed=(200,400,401,403,404) if action!="portal_overview" and action!="portal_orders" else (200,400,401,403)
                if set(result)!={"status","body"} or type(status) is not int or status not in allowed or not isinstance(result["body"],dict):raise OSError("portal response")
                return self.reply(status,result["body"],cookies=[cookie(COOKIE,"","/portal-api",0)] if status==401 else ())
            if u.query:raise ValueError("query")
            if u.path in ("/portal-api/session","/portal-api/access/client","/portal-api/access/admin"):
                handle=self.read_cookie(COOKIE)
                context=one("context",handle).get("context") if handle else None
                if context is None:return self.reply(401,{"code":"UNAUTHENTICATED"},cookies=[cookie(COOKIE,"","/portal-api",0)])
                if u.path.endswith("/session"):return self.reply(200,context)
                capability=u.path.rsplit("/",1)[1]
                if context.get(capability) is not True:return self.reply(403,{"code":"FORBIDDEN"})
                return self.reply(200,{"scope":capability,"tenant":context["tenant"]})
            return self.reply(404,{"code":"NOT_FOUND"})
        except PermissionError:self.reply(403,{"code":"FORBIDDEN"})
        except (ValueError,KeyError,TypeError,UnicodeError):self.reply(400,{"code":"INVALID_INPUT"})
        except (OSError,subprocess.SubprocessError,TimeoutError):self.reply(503,{"code":"UNAVAILABLE"})
    do_GET=dispatch
    do_POST=dispatch
    do_HEAD=dispatch
    do_OPTIONS=dispatch
class Server(http.server.ThreadingHTTPServer):
    daemon_threads=True
    request_queue_size=16
    slots=threading.BoundedSemaphore(16)
    def process_request(self,request,address):
        if not self.slots.acquire(blocking=False):self.shutdown_request(request);return
        try:super().process_request(request,address)
        except BaseException:self.slots.release();raise
    def process_request_thread(self,*args):
        try:super().process_request_thread(*args)
        finally:self.slots.release()
    def service_actions(self):
        with LOCK:prune()
    def handle_error(self,*_):pass
if __name__=="__main__":
    with Server(("127.0.0.1",55487),Handler) as server:
        print("READY_U02_LOCAL_ONLY",flush=True)
        try:server.serve_forever()
        finally:
            with LOCK:
                for _,p,_,_ in PENDING.values():terminate(p)

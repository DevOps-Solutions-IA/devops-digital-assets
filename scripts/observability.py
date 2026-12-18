"""Local-only bounded telemetry; all labels are generated internally."""
import collections
import json
import os
from pathlib import Path
import secrets
import threading
import time

OPERATIONS=frozenset(("health","live","requestQuote","getQuote","acceptQuote","approveQuote","getOrder","cancelOrder","orderEvents","bankWebhook","unclassified","saturated"))
BUCKETS=(5,20,100,500,2000,12000)
STAGES=frozenset(("http","worker","db_connect"))
OUTCOMES=frozenset(("ok","denied","error","rejected"))
def trace_id():
    return secrets.token_hex(16)
def span_id():
    return secrets.token_hex(8)
def elapsed(start):
    return min(120000,max(0,(time.monotonic_ns()-start)//1_000_000))
class Telemetry:
    def __init__(self):
        self.lock=threading.Lock()
        self.counts=collections.Counter()
        self.durations=collections.Counter()
        self.active=0
        self.started=time.time()
        self.path=None
    def configure(self, socket_path, root):
        directory=Path(socket_path).resolve(strict=True)
        if directory.name!="socket" or root.resolve() not in directory.parents or directory.parent.stat().st_mode&0o077:
            raise ValueError("private laboratory required")
        self.path=directory.parent/"observability.json"
    def activity(self, n):
        with self.lock:self.active+=n
    def event(self, operation, stage, trace, span, parent, duration, outcome, status=None):
        if operation not in OPERATIONS or stage not in STAGES or outcome not in OUTCOMES:raise ValueError("telemetry label")
        if type(duration) is not int or not 0<=duration<=120000:raise ValueError("telemetry duration")
        value={"timestamp":int(time.time()),"operation":operation,"stage":stage,"trace_id":trace,"span_id":span,
               "parent_span_id":parent,"duration_ms":duration,"outcome":outcome}
        if status is not None:value["status"]=status
        with self.lock:
            self.counts[(operation,stage,outcome)]+=1
            self.durations[(operation,stage,"sum_ms")]+=duration
            for boundary in BUCKETS:
                if duration<=boundary:self.durations[(operation,stage,str(boundary))]+=1
            # No request headers, paths, identities, payload, SQL or stderr text.
            print(json.dumps(value,separators=(",",":")),flush=True)
    def worker_records(self, raw, operation, trace, parent):
        if len(raw)>16384:return False
        records=[]
        try:
            for line in raw.splitlines():
                v=json.loads(line)
                if set(v)!={"stage","duration_ms","outcome"} or v["stage"]!="db_connect" or v["outcome"] not in ("ok","error") or type(v["duration_ms"]) is not int or not 0<=v["duration_ms"]<=120000:
                    return False
                records.append(v)
            if len(records)>64:return False
        except (ValueError,TypeError):return False
        for v in records:
            self.event(operation,"db_connect",trace,span_id(),parent,v["duration_ms"],v["outcome"])
        return True
    def publish(self):
        if self.path is None:return
        with self.lock:
            doc={"schema":1,"mode":"LAB_ONLY","started":self.started,"heartbeat":time.time(),"active":self.active,
                 "counts":[{"operation":o,"stage":s,"outcome":r,"count":v} for (o,s,r),v in sorted(self.counts.items())],
                 "durations":[{"operation":o,"stage":s,"bucket":b,"value":v} for (o,s,b),v in sorted(self.durations.items())]}
            # Fixed path in private per-run directory; atomic visibility.
            tmp=self.path.with_suffix(".tmp")
            fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_TRUNC|os.O_NOFOLLOW,0o600)
            with os.fdopen(fd,"w") as f:json.dump(doc,f,separators=(",",":"))
            os.replace(tmp,self.path)
TEL=Telemetry()

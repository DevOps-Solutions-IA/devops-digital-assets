"""Actual isolated PostgreSQL, HTTP traces, alerting and recoverable local projections."""
from concurrent.futures import ThreadPoolExecutor
import http.client
import json
import os
from pathlib import Path
import re
import socket as net
import subprocess
import sys
import time
from observability_status import collect

socket=os.environ["DDA_API_SOCKET"]
port=int(os.environ["DDA_API_PGPORT"])
pg="/usr/lib/postgresql/18/bin/psql"
lab=Path(socket).parent
session="00000000-0000-0000-0000-000000000001"
def sql(q,role=None,allow_failure=False,options=""):
    cmd=[pg,"-X","-w","-At","-v","ON_ERROR_STOP=1","-h",socket,"-p",str(port),"-d","postgres"]
    if role:cmd+=["-U",role]
    result=subprocess.run(cmd+["-c",q],capture_output=True,text=True,env={**os.environ,"PGOPTIONS":options},timeout=10)
    if allow_failure:assert result.returncode!=0;return
    assert result.returncode==0,result.stderr
    return result.stdout.strip()
def snapshot():return json.loads(sql("SELECT observability.snapshot()","lab_observer"))
def req(path,extra=None):
    c=http.client.HTTPConnection("127.0.0.1",int(os.environ["DDA_API_PORT"]),timeout=15)
    try:
        c.request("GET",path,headers=extra or {})
        r=c.getresponse();result=(r.status,r.getheader("X-Request-ID"),json.loads(r.read()))
        assert re.fullmatch("[a-f0-9]{32}",result[1])
        return result
    finally:c.close()
def check_health():
    assert req("/v1/live")[0]==200
    assert req("/v1/health")[0]==200
check_health()
assert req("/v1/private-do-not-log?secret=sentinel")[0]==404
status,trace,_=req("/v1/health",{"X-Request-ID":"PII-SENTINEL","Authorization":"Bearer DO-NOT-LOG"})
assert status==200
time.sleep(1)
logs=[json.loads(x) for x in (lab/"api.log").read_text().splitlines()]
assert all(set(x)<=set(("timestamp","operation","stage","trace_id","span_id","parent_span_id","duration_ms","outcome","status")) for x in logs)
assert all(s not in (lab/"api.log").read_text() for s in ("PII-SENTINEL","DO-NOT-LOG","secret=sentinel","private-do-not-log"))
chain={x["stage"]:x for x in logs if x["trace_id"]==trace}
assert set(chain)=={"http","worker","db_connect"}
assert chain["http"]["span_id"]==chain["worker"]["parent_span_id"]
assert chain["worker"]["span_id"]==chain["db_connect"]["parent_span_id"]
assert chain["http"]["parent_span_id"] is None
assert all(x["outcome"]=="ok" for x in chain.values())
bank_traces={x["trace_id"] for x in logs if x["operation"]=="bankWebhook" and x["stage"]=="http" and x["status"]==200}
assert bank_traces and all(any(x["trace_id"]==t and x["stage"]=="db_connect" and x["outcome"]=="ok" for x in logs) for t in bank_traces)
print("PASS correlated real worker/DB spans including signed bank route, generated request ID, redacted logs")
# Saturation via the eight real connection slots, only in this isolated gateway.
connections=[]
try:
    for _ in range(8):connections.append(net.create_connection(("127.0.0.1",int(os.environ["DDA_API_PORT"])),timeout=2))
    for _ in range(15):
        if collect(socket,port)["gateway"]["active"]==8:break
        time.sleep(.05)
    else:raise AssertionError("eight active slots not observed")
    assert req("/v1/live")[0]==503
finally:
    for c in connections:c.close()
time.sleep(.7)
assert "GATEWAY_SATURATION_OBSERVED" in collect(socket,port)["alerts"]
check_health()
print("PASS actual gateway saturation and recovery")
for query in ("SELECT * FROM orders.order_outbox","SELECT * FROM observability.delivery_attempt","SELECT * FROM identity.auth_session","SELECT observability.consume('"+session+"','orders',1)"):
    sql(query,"lab_observer",allow_failure=True)
sql("SELECT observability.snapshot()","lab_fin_a",allow_failure=True)
sql("SELECT orders.consume_local('"+session+"',1)","lab_fin_b",allow_failure=True)
print("PASS read-only aggregates, no financial raw data or cross-tenant consume")
for kind,table,function in (("orders","orders.local_projection","orders.consume_local"),("ledger","ledger.local_summary","ledger.consume_verified")):
    before=snapshot()[kind]
    assert before["pending"]>0,(kind,before)
    blocker=subprocess.Popen([pg,"-X","-w","-At","-v","ON_ERROR_STOP=1","-c",f"BEGIN; LOCK TABLE {table} IN SHARE MODE; SELECT pg_sleep(4); COMMIT"],stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
    try:
        for _ in range(40):
            if sql(f"SELECT count(*) FROM pg_locks WHERE relation='{table}'::regclass AND mode='ShareLock' AND granted")!="0":break
            time.sleep(.05)
        else:raise AssertionError("lock not acquired")
        assert sql(f"SELECT {function}('{session}',1)","lab_fin_a",options="-c lock_timeout=200ms")=="0"
        failed=snapshot()[kind]
        assert failed["pending"]==before["pending"] and failed["failed_pending"]==before["failed_pending"]+1
        assert failed["failed_attempts"]==before["failed_attempts"]+1
        assert kind.upper()+"_FAILED_PENDING" in collect(socket,port)["alerts"]
    finally:
        assert blocker.wait(timeout=8)==0
    # Real service restart preserves the failed event and proves liveness != readiness.
    ctl=["/usr/lib/postgresql/18/bin/pg_ctl","-D",str(lab/"data")]
    subprocess.run(ctl+["-m","fast","-w","stop"],check=True,stdout=subprocess.DEVNULL)
    try:
        assert req("/v1/live")[0]==200 and req("/v1/health")[0]==503
        assert "DATABASE_OBSERVABILITY_UNAVAILABLE" in collect(socket,port)["alerts"]
    finally:
        subprocess.run(ctl+["-l",str(lab/"postgres.log"),"-o",f"-k {socket} -h '' -p {port}","-w","start"],check=True,stdout=subprocess.DEVNULL)
    check_health()
    assert snapshot()[kind]==failed or all(snapshot()[kind][key]==failed[key] for key in failed if key!="oldest_seconds")
    assert sql(f"SELECT {function}('{session}',1)","lab_fin_a")=="1"
    after=snapshot()[kind]
    assert after["pending"]==failed["pending"]-1 and after["failed_pending"]==before["failed_pending"]
    assert after["failed_attempts"]==failed["failed_attempts"] and after["projected_attempts"]==before["projected_attempts"]+1
    print("PASS",kind,"real lock failure persisted across restart; explicit local retry, no duplicate projection")
    assert kind.upper()+"_FAILED_PENDING" not in collect(socket,port)["alerts"]
    outbox="orders.order_outbox" if kind=="orders" else "ledger.outbox"
    other=int(sql(f"SELECT count(*) FROM {outbox} e WHERE e.tenant_id='b' AND NOT EXISTS(SELECT 1 FROM {table} p WHERE p.tenant_id=e.tenant_id AND p.event_id=e.event_id)"))
    with ThreadPoolExecutor(max_workers=2) as pool:
        futures=[pool.submit(sql,f"SELECT {function}('{session}',100)","lab_fin_a") for _ in range(2)]
        processed=sum(int(f.result()) for f in futures)
    drained=snapshot()[kind]
    assert drained["pending"]==other and drained["failed_pending"]==0
    assert processed==after["pending"]-other and drained["projected_attempts"]==after["projected_attempts"]+processed
    assert drained["failed_attempts"]==failed["failed_attempts"]
    print("PASS",kind,"concurrent authorized consumption drains tenant a without duplicate attempts")
    if other:
        assert int(sql(f"SELECT {function}('00000000-0000-0000-0000-000000000002',100)","lab_fin_b"))==other
    assert snapshot()[kind]["pending"]==0
    print("PASS",kind,"separate tenant scope, complete local projections")
# Dedicated journal keeps failure evidence immutable.
sql("UPDATE observability.delivery_attempt SET outcome='PROJECTED'",allow_failure=True)
time.sleep(1)
metrics=collect(socket,port)
assert metrics["gateway"]["active"]==0
assert any(x["stage"]=="http" and x["outcome"]=="error" for x in metrics["gateway"]["counts"])
assert any(x["stage"]=="db_connect" and x["outcome"]=="error" for x in metrics["gateway"]["counts"])
assert any(x["bucket"]=="sum_ms" for x in metrics["gateway"]["durations"])
print("PASS real metrics and outage alert; immutable historical attempts")
assert req("/v1/live")[2]=={"status":"alive","mode":"LAB_ONLY","real_funds":False}
spec=json.loads((Path(__file__).resolve().parents[1]/"contracts/openapi-v1.json").read_text())
assert spec["paths"]["/v1/live"]["get"]["responses"]["200"]["headers"]["X-Request-ID"]["schema"]["pattern"]=="^[a-f0-9]{32}$"
print(json.dumps({"alerts":metrics["alerts"],"queues":metrics["queues"],"http_requests":sum(x["count"] for x in metrics["gateway"]["counts"] if x["stage"]=="http"),"db_connect_spans":sum(x["count"] for x in metrics["gateway"]["counts"] if x["stage"]=="db_connect")},sort_keys=True))

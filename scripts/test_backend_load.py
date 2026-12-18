"""Bounded B19 workload against the actual loopback API; no new dependencies."""
from concurrent.futures import ThreadPoolExecutor
import json
import math
import os
from pathlib import Path
import time

def exercise(Client, ApiError, verify_event, op, ap, other, quote, order, key, bank, sql):
    # Only the exact disposable institutional lab and loopback SDK.
    root=Path.cwd().resolve()
    socket=Path(os.environ["DDA_API_SOCKET"]).resolve()
    assert socket.is_relative_to(root/"target") and socket.parent.name.startswith("pg-institutional-api.")
    assert os.environ["DDA_API_PORT"]=="55492" and os.environ["DDA_API_PGPORT"]=="55493"
    before=sql("SELECT json_build_array((SELECT count(*) FROM orders.order_outbox),(SELECT count(*) FROM ledger.journal),(SELECT count(*) FROM settlement.bank_event))")
    def batch(name,count,parallel,budget,operation,expected):
        def measure(i):
            started=time.monotonic_ns()
            try:
                value=operation(i)
                ok=expected(value)
                outcome="EXPECTED" if ok else "UNEXPECTED_RESPONSE"
            except ApiError as e:
                outcome="HTTP_"+str(e.status)
            except Exception as e:
                outcome=type(e).__name__
            return {"sequence":i,"duration_ms":round((time.monotonic_ns()-started)/1e6,3),"outcome":outcome}
        started=time.monotonic()
        with ThreadPoolExecutor(max_workers=parallel) as workers:
            samples=list(workers.map(measure,range(count)))
        elapsed=time.monotonic()-started
        timings=sorted(x["duration_ms"] for x in samples)
        p95=timings[math.ceil(.95*count)-1]
        passed=sum(x["outcome"]=="EXPECTED" for x in samples)
        result={"name":name,"count":count,"concurrency":parallel,"expected":passed,
                "p95_ms":p95,"p50_ms":timings[math.ceil(.5*count)-1],"max_ms":timings[-1],
                "budget_ms":budget,"elapsed_seconds":round(elapsed,3),
                "requests_per_second":round(count/elapsed,2),"samples":samples}
        print("B19_LOAD "+json.dumps(result,sort_keys=True),flush=True)
        assert passed==count and p95<=budget,(name,passed,count,p95,budget)
    batch("liveness",200,4,250,lambda _:Client().live(),
          lambda v:v=={"status":"alive","mode":"LAB_ONLY","real_funds":False})
    batch("readiness",120,4,1000,lambda _:Client().health(),
          lambda v:v.get("real_funds") is False and v.get("mode")=="LAB_ONLY")
    # Respect the actual 30/minute quota, without altering counters or authority.
    for subject,needed in (("op",8),("ap",8)):
        used=sql(f"SELECT coalesce((SELECT used FROM institutional.quota WHERE tenant_id='a' AND subject='{subject}' AND minute_epoch=floor(extract(epoch FROM clock_timestamp())/60)::bigint),0)")
        if int(used)+needed>30:
            time.sleep(61-time.time()%60)
    batch("real_oidc_quote_read",4,2,1000,lambda _:op.getQuote(quote["quote_id"]),
          lambda v:v==quote)
    def forbidden(client):
        try:client.getOrder(order)
        except ApiError as e:return e.status
        return 200
    batch("operator_role_negative",4,2,1000,lambda _:forbidden(op),lambda status:status==403)
    batch("approver_order_and_signed_event",8,2,1000,
          lambda i:ap.orderEvents("0",10) if i%2 else ap.getOrder(order),
          lambda v:v.get("status")=="AWAITING_WALLET_AND_FUNDING" or
          any(verify_event(e,key)["order_id"]==order for e in v.get("events",[])))
    batch("signed_bank_idempotent_replay",40,4,1000,lambda _:Client().bankWebhook(bank),
          lambda v:v=={"recorded":False,"mode":"LAB_ONLY"})
    def cross_tenant(_):
        try:other.getOrder(order)
        except ApiError as e:return e.status
        return 200
    batch("cross_tenant_negative",8,4,1000,cross_tenant,lambda status:status==403)
    after=sql("SELECT json_build_array((SELECT count(*) FROM orders.order_outbox),(SELECT count(*) FROM ledger.journal),(SELECT count(*) FROM settlement.bank_event))")
    assert before==after
    print("B19_LOAD PASS 384 bounded requests, exact expected responses, no extra committed journals/order events/bank observations; synthetic only",flush=True)

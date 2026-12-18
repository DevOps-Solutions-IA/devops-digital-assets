"""Exercise actual HTTP and SDK against an isolated database and real OIDC session."""
import base64, concurrent.futures, hashlib, hmac, http.client, json, os, socket, subprocess, sys, time
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"sdk"))
from institutional import Client, ApiError, verify_event, sign_bank_observation
HOST=Path(os.environ["PGHOST"]).resolve()
assert HOST.is_relative_to(Path.cwd()/"target") and HOST.name=="socket"
def sql(q):
    return subprocess.check_output(["/usr/lib/postgresql/18/bin/psql","-X","-qAt","-v","ON_ERROR_STOP=1","-c",q],text=True,timeout=8).strip()
def denied(status,fn):
    try:fn()
    except ApiError as e:
        assert e.status==status,(e.status,e.body)
        return e.body
    raise AssertionError("request unexpectedly passed")
op=Client(os.environ["DDA_API_SESSION"],language="es")
ap=Client("00000000-0000-0000-0000-000000000012")
other=Client("00000000-0000-0000-0000-000000000013")
no_mfa=Client("00000000-0000-0000-0000-000000000014")
live=Client().live();assert live["status"]=="alive"
health=Client().health();assert health["real_funds"] is False
req={"principal":{"asset":"USD","minor_units":"100000000"},"target_asset":"USDT_TRON","case_ref":"order-case","wallet_ref":"lab-wallet"}
localized=denied(401,lambda:Client(language="es").requestQuote(req,"missing"));assert localized["language"]=="es"
denied(403,lambda:ap.requestQuote(req,"wrong-role"))
denied(400,lambda:op.requestQuote({**req,"tenant_id":"b"},"injection"))
denied(400,lambda:op.requestQuote({**req,"principal":{"asset":"USD","minor_units":1000}},"number"))
# Parallel identical requests persist one quote; conflict on changed semantic input.
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    a,b=list(pool.map(lambda _:op.requestQuote(req,"quote-key"),range(2)))
assert a==b and sql("SELECT count(*) FROM institutional.quote_request WHERE idem='quote-key'")=="1"
assert set(a)=={"quote_id","principal","delivery","fee","total","terms_hash","expires_at","wallet_ref","fee_bps"}
assert a["principal"]["minor_units"]=="100000000" and len(a["terms_hash"])==64
assert sql("SELECT count(*) FROM orders.route_evidence WHERE document->>'curve_version'='1'")=="1"
print("PASS RFQ uses persisted verified B15 model and complete route replay")
denied(409,lambda:op.requestQuote({**req,"principal":{"asset":"USD","minor_units":"99999999"}},"quote-key"))
qid=a["quote_id"]
assert op.getQuote(qid)==a and ap.getQuote(qid)==a
denied(403,lambda:other.getQuote(qid))
denied(403,lambda:op.acceptQuote(qid,{"terms_hash":"f"*64}))
terms={"terms_hash":a["terms_hash"]}
accept=op.acceptQuote(qid,terms);assert accept["new"] is True
assert op.acceptQuote(qid,terms)["new"] is False
denied(403,lambda:op.approveQuote(qid,terms,"approve-key"))
denied(403,lambda:no_mfa.approveQuote(qid,terms,"approve-key"))
approved=ap.approveQuote(qid,terms,"approve-key");oid=approved["order_id"]
assert ap.approveQuote(qid,terms,"approve-key")["order_id"]==oid
assert ap.getOrder(oid)["status"]=="AWAITING_WALLET_AND_FUNDING"
denied(403,lambda:other.getOrder(oid))
assert sql("SELECT count(*) FROM orders.order_outbox")== "1"
print("PASS real local OIDC MFA -> HTTP quote / concurrent idempotency / distinct approval / status / cross-tenant")
# Signed durable event feed; wrong signature/key denied.
event_feed=ap.orderEvents("0",10);events=event_feed["events"];assert len(events)==1
master=base64.urlsafe_b64decode(json.loads((Path(os.environ["DDA_API_SOCKET"]).parent/"api-secrets.json").read_text())["event"]+"=")
k=hmac.new(master,b"a",hashlib.sha256).digest()
event=verify_event(events[0],k);assert event["order_id"]==oid and event["type"]=="order.client_approved.v1"
assert ap.orderEvents(event["event_id"],10)["events"]==[]
assert other.orderEvents("0",10)["events"]==[]
try:verify_event({**events[0],"payload":events[0]["payload"]+" "},k)
except ValueError:pass
else:raise AssertionError("tamper accepted")
assert ap.orderEvents("0",10)["events"]==events
print("PASS signed scoped outbox event replay, verified client SDK, tamper and cross-tenant denial")
# Authenticated inbound synthetic bank observation for an actually approved order.
sql(f"SET SESSION AUTHORIZATION lab_bank_observer; SELECT settlement.bind_funding({int(oid)},'api-bank-ref')")
epoch=int(time.time())
webhook={"tenant":"a","reference":"api-bank-ref","event_id":"api-bank-event","sequence":1,"principal":req["principal"],"observed_at":epoch,"status":"PENDING"}
wire={"schema":"DDA_SYNTHETIC_COBRE_V1","tenant":"a","reference":"api-bank-ref","event":"api-bank-event","sequence":1,"asset":"USD","minor_units":"100000000","observed_at":epoch,"status":"Pending"}
bk=base64.urlsafe_b64decode(json.loads((Path(os.environ["DDA_API_SOCKET"]).parent/"api-secrets.json").read_text())["bank"]+"=")
tag=base64.urlsafe_b64encode(hmac.new(bk,json.dumps(wire,separators=(",",":")).encode(),hashlib.sha256).digest()).decode().rstrip("=")
assert sign_bank_observation(webhook,bk)["signature"]==tag
denied(401,lambda:Client().bankWebhook({**webhook,"signature":"A"*43}))
bank_response=Client().bankWebhook({**webhook,"signature":tag});assert bank_response["recorded"] is True
assert Client().bankWebhook({**webhook,"signature":tag})["recorded"] is False
def signed(w,patch):
    event={**w,**patch}
    canonical={**wire,"event":event["event_id"],"sequence":event["sequence"],"status":event["status"].title()}
    return {**event,"signature":base64.urlsafe_b64encode(hmac.new(bk,json.dumps(canonical,separators=(",",":")).encode(),hashlib.sha256).digest()).decode().rstrip("=")}
denied(409,lambda:Client().bankWebhook(signed(webhook,{"status":"CONFIRMED"})))
denied(422,lambda:Client().bankWebhook(signed(webhook,{"event_id":"invalid-transition","sequence":2,"status":"REVERSED"})))

assert sql("SELECT count(*) FROM settlement.bank_event WHERE event_id='api-bank-event'")=="1"
denied(403,lambda:ap.cancelOrder(oid,{"reason":"CLIENT_REQUEST"}))
print("PASS actual authenticated bank webhook, tamper/replay and pending-funding cancellation denied")
# Separate order cancellation, preserve order evidence.
q2=op.requestQuote(req,"quote-cancel")
t2={"terms_hash":q2["terms_hash"]}
op.acceptQuote(q2["quote_id"],t2)
o2=ap.approveQuote(q2["quote_id"],t2,"approve-cancel")["order_id"]
cancel=ap.cancelOrder(o2,{"reason":"CLIENT_REQUEST"});assert cancel["new"] is True
assert ap.cancelOrder(o2,{"reason":"CLIENT_REQUEST"})["new"] is False
order_response=ap.getOrder(o2);assert order_response["status"]=="CANCELLED"
# Actual response schema, not mocked examples; the validator uses previously admitted dependencies.
samples=[("get","/v1/live",200,live),("get","/v1/health",200,health),("post","/v1/quotes",201,a),("get","/v1/quotes/{quote_id}",200,a),
 ("post","/v1/quotes/{quote_id}/accept",200,accept),("post","/v1/quotes/{quote_id}/approve",201,approved),
 ("get","/v1/orders/{order_id}",200,order_response),("post","/v1/orders/{order_id}/cancel",200,cancel),
 ("get","/v1/order-events",200,event_feed),("post","/v1/webhooks/bank",200,bank_response),("post","/v1/quotes",401,localized)]
subprocess.run(["target/admission-f01-014/validator-venv/bin/python","scripts/validate_institutional_responses.py"],input=json.dumps(samples),text=True,check=True)
# HTTP framing negatives use raw loopback only; no ambiguous duplicate request bodies.
def framing(raw,expected):
    with socket.create_connection(("127.0.0.1",55492),timeout=3) as client:
        client.sendall(raw)
        response=client.recv(4096)
        assert response.startswith(f"HTTP/1.1 {expected} ".encode()),response.splitlines()[0]
framing(b"POST /v1/quotes HTTP/1.1\r\nHost: 127.0.0.1:55492\r\nContent-Length: 2\r\nContent-Length: 3\r\nContent-Type: application/json\r\n\r\n{}",400)
framing(b"POST /v1/quotes HTTP/1.1\r\nHost: 127.0.0.1:55492\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n",400)
framing(b"GET /v1/health HTTP/1.1\r\nHost: example.invalid\r\n\r\n",400)
framing(b"POST /v1/quotes HTTP/1.1\r\nHost: 127.0.0.1:55492\r\nContent-Length: 18000\r\nContent-Type: application/json\r\n\r\n",413)
print("PASS duplicate framing, chunked request, foreign host and oversized body rejected")
# Race: an administrator owns the final INSERT table lock and the authority row.
# Observe the worker blocked; revoke while waiting; no quote may be inserted.
def authority_race(mode):
    label="race-"+mode
    lock=("SELECT 1 FROM orders.quote_source WHERE login_name='lab_quote_source' FOR UPDATE" if mode=="source"
          else "SELECT 1 FROM identity.membership WHERE tenant_id='a' AND subject='ra' FOR UPDATE")
    update=("UPDATE orders.quote_source SET active=false WHERE login_name='lab_quote_source'" if mode=="source"
          else "UPDATE identity.membership SET active=false WHERE tenant_id='a' AND subject='ra'")
    with subprocess.Popen(["/usr/lib/postgresql/18/bin/psql","-X","-qAt","-v","ON_ERROR_STOP=1"],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as holder:
        try:
            print("BEGIN; LOCK orders.lab_quote IN SHARE MODE; "+lock+"; SELECT 'locked';",file=holder.stdin,flush=True)
            assert holder.stdout.readline().strip()=="1"
            assert holder.stdout.readline().strip()=="locked"
            with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
                future=pool.submit(op.requestQuote,req,label)
                for _ in range(70):
                    if sql("SELECT count(*) FROM pg_stat_activity WHERE usename='lab_quote_source' AND wait_event_type='Lock'")=="1":break
                    time.sleep(.02)
                else:raise RuntimeError("authority race wait not observed")
                print(update+"; COMMIT;",file=holder.stdin,flush=True)
                try:future.result(timeout=10); status=201
                except ApiError as e:status=e.status
            count=sql(f"SELECT count(*) FROM institutional.quote_request WHERE idem='{label}'")
            print(label,"wait observed, HTTP",status,"quote rows",count,flush=True)
        finally:
            holder.stdin.close()
    sql(update.replace("active=false","active=true"))
    return status,count
races=[authority_race("source"),authority_race("reviewer")]
assert races==[(403,"0"),(403,"0")],races
print("PASS source/reviewer authorization during observed publication waits")
# Preserve prior quote even if a newer malformed synthetic model is admitted as a document.
sql("""SET SESSION AUTHORIZATION lab_fin_a; SELECT financial_policy.save_model('00000000-0000-0000-0000-000000000001',2,'{"schema":"DDA_SYNTHETIC_MODEL_V1","version":2}')""")
assert op.requestQuote(req,"quote-key")==a
denied(422,lambda:op.requestQuote(req,"new-invalid-model"))
assert sql("SELECT count(*) FROM institutional.quote_request WHERE idem='new-invalid-model'")=="0"
print("PASS immutable replay survives invalid later model; new RFQ fails closed")
# B19 run only while the real OIDC-authenticated operator's session is still valid.
if os.environ.get("DDA_B19_ACCEPTANCE")=="1":
    from test_backend_load import exercise
    exercise(Client, ApiError, verify_event, op, ap, other, a, oid, k, {**webhook,"signature":tag}, sql)
# Durable rate limit: set controlled fixture to 29 in the current minute then observe limit.
if int(time.time())%60>=57:time.sleep(4)
sql("UPDATE institutional.quota SET used=29,minute_epoch=floor(extract(epoch FROM clock_timestamp())/60)::bigint WHERE tenant_id='a' AND subject='op'")
op.getQuote(qid)
denied(429,lambda:op.getQuote(qid))
denied(429,lambda:Client("00000000-0000-0000-0000-000000000011").getQuote(qid))
sql("UPDATE identity.auth_session SET revoked_at=clock_timestamp() WHERE tenant_id='a' AND subject='op' AND revoked_at IS NULL")
denied(401,lambda:op.getQuote(qid))
print("PASS cancellation, authoritative session revocation, durable quota and local Spanish errors")

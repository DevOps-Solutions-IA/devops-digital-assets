#!/usr/bin/env python3
import concurrent.futures,json,urllib.request,urllib.error,subprocess,os
from pathlib import Path
from jsonschema import Draft202012Validator
root=Path.cwd()
assert (root/"scripts/projectctl.py").is_file() and (root/"governance/PROJECT.json").is_file()
assert Path(os.environ["PGHOST"]).resolve().is_relative_to(root/"target")
URL="http://127.0.0.1:55502"
SPEC=json.loads((root/"contracts/frontend-portal-quotes-v1.json").read_text())
VALIDATED=0
OPENER=urllib.request.build_opener(urllib.request.ProxyHandler({}))
def call(path,handle=None,data=None,key=None,origin=URL,expected=200,additional=None):
    headers={"Origin":origin,**(additional or {})}
    if handle:headers["Cookie"]="dda_web="+handle*43
    if data is not None:headers["Content-Type"]="application/json"
    if key:headers["Idempotency-Key"]=key
    r=urllib.request.Request(URL+"/portal-api/client/"+path,data=json.dumps(data).encode() if data is not None else None,headers=headers)
    try:res=OPENER.open(r,timeout=22)
    except urllib.error.HTTPError as e:res=e
    with res:
        status=res.status;obj=json.loads(res.read())
        assert res.headers.get("Cache-Control")=="no-store"
    assert status==expected,(path,status,expected,obj.get("code"))
    global VALIDATED
    pattern=path.split("?")[0]
    if pattern.startswith("quotes/"):
        bits=pattern.split("/")
        pattern="quotes/{quote_id}"+("/"+bits[2] if len(bits)==3 else "")
    endpoint=SPEC["paths"]["/portal-api/client/"+pattern]
    schema=endpoint["POST".lower() if data is not None else "get"]["responses"][str(status)]["content"]["application/json"]["schema"]
    Draft202012Validator({**schema,"components":SPEC["components"]}).validate(obj)
    VALIDATED+=1
    return obj
def sql(q):
    return subprocess.check_output(["/usr/lib/postgresql/18/bin/psql","-X","-qAt","-v","ON_ERROR_STOP=1","-c",q],text=True,timeout=8).strip()
req={"principal":{"asset":"USD","minor_units":"100000000"},"target_asset":"USDT_TRON","case_ref":"order-case","wallet_ref":"lab-wallet"}
call("quotes?before=&limit=5",expected=401)
for h in ("t","f"):call("quotes?before=&limit=5",h,expected=403)
for h in ("r","x"):call("quotes?before=&limit=5",h,expected=401)
call("quotes?before=&limit=5&tenant=a","o",expected=400)
call("quotes?before=&limit=21","o",expected=400)
call("quotes?before=&limit=5","o",origin="http://127.0.0.1:9999",expected=403)
call("quotes?before=&limit=5","o",additional={"Authorization":"Bearer synthetic"},expected=400)
call("quotes","o",req,"bad-key",expected=403,additional={"Sec-Fetch-Site":"cross-site"})
call("quotes","n",req,"no-mfa",expected=403)
call("quotes","a",req,"wrong-role",expected=403)
call("quotes","o",req,expected=400)
call("quotes","o",{**req,"tenant":"b"},"injection",expected=400)
call("quotes","o",{**req,"principal":{"asset":"USD","minor_units":100}},"float",expected=400)
call("quotes","o",req,"wrong-origin",origin="http://127.0.0.1:9999",expected=403)
call("quotes","o",{**req,"case_ref":"missing-case"},"kyb-denied",expected=403)
call("quotes","o",{**req,"wallet_ref":"missing-wallet"},"wallet-denied",expected=403)
opts=call("quote-options","o")
assert {"case_ref":"order-case","asset":"USD"} in opts["cases"]
assert {"wallet_ref":"lab-wallet","asset":"USDT_TRON"} in opts["wallets"]
call("quote-options","a",expected=403)
assert sql("SELECT count(*) FROM institutional.quote_request WHERE idem IN ('kyb-denied','wallet-denied','injection','no-mfa')")=="0"
print("PASS cookie-only, same-origin, strict input, role, MFA, tenant, KYB and wallet negatives",flush=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    first,second=pool.map(lambda _:call("quotes","o",req,"u03b-http-rfq",expected=201),range(2))
assert first==second and sql("SELECT count(*) FROM institutional.quote_request WHERE idem='u03b-http-rfq'")=="1"
assert set(first)=={"quote_id","principal","delivery","fee","total","terms_hash","expires_at","wallet_ref","fee_bps"}
assert first["principal"]=={"asset":"USD","minor_units":"100000000","scale":2,"network":"FIAT"}
assert first["delivery"]["network"]=="TRON" and first["delivery"]["scale"]==6
qid=first["quote_id"]; assert len(qid)==36
call("quotes","o",{**req,"principal":{"asset":"USD","minor_units":"99999999"}},"u03b-http-rfq",expected=409)
assert call("quotes/"+qid,"o")==first==call("quotes/"+qid,"a")
call("quotes/"+qid,"b",expected=403)
assert call("quotes?before=&limit=5","b")=={"items":[],"next_before":None}
assert any(x["quote_id"]==qid and x["status"]=="OFFERED" for x in call("quotes?before=&limit=20","a")["items"])
terms={"terms_hash":first["terms_hash"]}
call("quotes/"+qid+"/approve","a",terms,"u03b-before-accept",expected=403)
call("quotes/"+qid+"/accept","o",{"terms_hash":"f"*64},expected=403)
call("quotes/u03b-expired/accept","o",{"terms_hash":"e"*64},expected=403)
call("quotes/"+qid+"/accept","a",terms,expected=403)
assert call("quotes/"+qid+"/accept","o",terms)=={"accepted":True,"new":True}
assert call("quotes/"+qid+"/accept","o",terms)=={"accepted":True,"new":False}
assert any(x["quote_id"]==qid and x["status"]=="ACCEPTED" for x in call("quotes?before=&limit=20","a")["items"])
for h in ("o","s","b"):call("quotes/"+qid+"/approve",h,terms,"u03b-http-approve",expected=403)
oid=call("quotes/"+qid+"/approve","a",terms,"u03b-http-approve",expected=201)
assert call("quotes/"+qid+"/approve","a",terms,"u03b-http-approve",expected=201)==oid
assert sql("SELECT count(*) FROM orders.approved_order WHERE idempotency_key='u03b-http-approve'")=="1"
assert sql("SELECT count(*) FROM orders.order_outbox e JOIN orders.approved_order o USING(tenant_id,order_id) WHERE o.idempotency_key='u03b-http-approve'")=="1"
assert any(x["quote_id"]==qid and x["status"]=="APPROVED" for x in call("quotes?before=&limit=20","a")["items"])
print("PASS real RFQ persisted, concurrent replay/conflict, immutable terms, expired denial, distinct approval, one outbox",flush=True)
second=call("quotes","o",req,"u03b-adverse-rfq",expected=201)
qid=second["quote_id"]; terms={"terms_hash":second["terms_hash"]}
call("quotes/"+qid+"/accept","o",terms)
sql("SET SESSION AUTHORIZATION lab_source_a; SELECT compliance.record_synthetic('order-case','{\"organization\":\"CLEAR\",\"beneficiaries\":\"CLEAR\",\"sanctions\":\"ADVERSE\",\"source_of_funds\":\"CLEAR\"}','USD','100000000',clock_timestamp(),clock_timestamp()+interval '1 hour')")
call("quotes/"+qid+"/approve","a",terms,"u03b-adverse-approve",expected=403)
assert sql("SELECT count(*) FROM orders.approved_order WHERE idempotency_key='u03b-adverse-approve'")=="0"
print("PASS new adverse compliance observation denies approval, no order",flush=True)

print('PASS actual OpenAPI response schema checks:',VALIDATED,flush=True)

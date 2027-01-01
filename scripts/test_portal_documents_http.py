#!/usr/bin/env python3
import json,urllib.request,urllib.error,subprocess,os
from pathlib import Path
root=Path.cwd()
assert (root/"scripts/projectctl.py").is_file() and (root/"governance/PROJECT.json").is_file()
assert Path(os.environ["PGHOST"]).resolve().is_relative_to(root/"target")
URL="http://127.0.0.1:55502"
OPENER=urllib.request.build_opener(urllib.request.ProxyHandler({}))
FORBIDDEN=("estimated_own_cost","income_tax","\"net\"","\"route\"","\"journal\"","\"ica\"","\"gmf\"","source_name","terms_hash")
def call(path,handle=None,origin=URL,expected=200,additional=None):
    headers={"Origin":origin,**(additional or {})}
    if handle:headers["Cookie"]="dda_web="+handle*43
    r=urllib.request.Request(URL+"/portal-api/client/"+path,headers=headers)
    try:res=OPENER.open(r,timeout=22)
    except urllib.error.HTTPError as e:res=e
    with res:
        status=res.status;obj=json.loads(res.read())
        assert res.headers.get("Cache-Control")=="no-store"
    assert status==expected,(path,status,expected,obj.get("code"))
    dumped=json.dumps(obj)
    for leak in FORBIDDEN:assert leak not in dumped,(path,leak)
    return obj
def sql(q):
    return subprocess.check_output(["/usr/lib/postgresql/18/bin/psql","-X","-qAt","-v","ON_ERROR_STOP=1","-c",q],text=True,timeout=8).strip()
oid=sql("SELECT order_id FROM settlement.reconciliation WHERE tenant_id='a'")
assert oid.isdigit()
call("documents?before=&limit=5",expected=401)
for h in ("o","v","n","s"):
    call("documents?before=&limit=5",h,expected=403)
    call("orders/"+oid+"/history",h,expected=403)
call("documents?before=&limit=5","f",expected=403)
for h in ("r","x"):call("documents?before=&limit=5",h,expected=401)
call("documents?before=&limit=5&tenant=a","a",expected=400)
call("documents?before=&limit=21","a",expected=400)
call("documents?before=bad&limit=5","a",expected=400)
call("documents?before=&limit=5","a",origin="http://127.0.0.1:9999",expected=403)
page=call("documents?before=&limit=5","a")
assert page["mode"]=="LAB_ONLY" and page["real_funds"] is False and len(page["items"])>=2
assert {x["kind"] for x in page["items"]}>= {"INVOICE_LAB","CREDIT_LAB"}
inv=call("documents/"+oid+"/INVOICE_LAB","a")
cred=call("documents/"+oid+"/CREDIT_LAB","a")
assert inv["principal"]=={"asset":"USD","minor_units":"100000000","scale":2,"network":"FIAT"}
assert inv["fee"]["minor_units"]=="2100000" and inv["iva"]["minor_units"]=="399000"
assert inv["legal_invoice"] is False and cred["reverses_digest"]==inv["digest"]
assert set(inv)=={"order_id","kind","digest","legal_invoice","status","principal","fee","iva","rounding","mode","real_funds"}
call("documents/"+oid+"/INVOICE_LAB","b",expected=404)
assert call("documents?before=&limit=5","b")["items"]==[]
hist=call("orders/"+oid+"/history","a")
assert hist["compensated"] is True and len(hist["documents"])==2 and len(hist["statements"])>=2
assert all(set(line)=={"kind","status","amount","original_amount","corrected"} for line in hist["statements"])
assert all(line["corrected"] is False or line["amount"]!=line["original_amount"] for line in hist["statements"])
call("orders/"+oid+"/history","b",expected=404)
call("documents/999999/INVOICE_LAB","a",expected=404)
print("PASS U03D HTTP documents, authorized download, history, tenant isolation and leak checks",flush=True)

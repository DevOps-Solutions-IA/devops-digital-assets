#!/usr/bin/env python3
import base64,concurrent.futures,hashlib,json,os,subprocess,urllib.request,urllib.error
from pathlib import Path
from jsonschema import Draft202012Validator
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding,PublicFormat
root=Path.cwd()
assert (root/'scripts/projectctl.py').is_file() and (root/'governance/PROJECT.json').is_file()
assert Path(os.environ['PGHOST']).resolve().is_relative_to(root/'target')
url='http://127.0.0.1:55502';opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
count=0
schema_count=0
spec=json.loads((root/"contracts/frontend-portal-wallet-registration-v1.json").read_text())
def sql(q):return subprocess.check_output(['/usr/lib/postgresql/18/bin/psql','-X','-qAt','-v','ON_ERROR_STOP=1','-c',q],text=True,timeout=8).strip()
def call(path,h=None,data=None,expected=200,extra=None):
    global count,schema_count
    headers={'Origin':url,**(extra or {})}
    if h:headers['Cookie']='dda_web='+h*43
    if data is not None:headers['Content-Type']='application/json'
    req=urllib.request.Request(url+'/portal-api/'+path,data=json.dumps(data).encode() if data is not None else None,headers=headers)
    try:r=opener.open(req,timeout=22)
    except urllib.error.HTTPError as exc:r=exc
    with r:
        obj=json.loads(r.read());status=r.status
        assert r.headers.get('Cache-Control')=='no-store'
    assert status in (expected if isinstance(expected,tuple) else (expected,)),(path,status,expected,obj.get('code'))
    if "/wallet-registrations" in path:
        parts=path.split("?")[0].split("/")
        pattern="/portal-api/"+"/".join(parts if len(parts)==2 else [*parts[:2],"{wallet_ref}",parts[-1]])
        schema=spec["paths"][pattern]["post" if data is not None else "get"]["responses"][str(status)]["content"]["application/json"]["schema"]
        Draft202012Validator({**schema,"components":spec["components"]}).validate(obj)
        schema_count+=1
    count+=1
    return obj
def sign(k,m):return base64.urlsafe_b64encode(k.sign(m.encode())).decode().rstrip('=')
k=Ed25519PrivateKey.generate();other=Ed25519PrivateKey.generate()
pub=k.public_key().public_bytes(Encoding.Raw,PublicFormat.Raw).hex()
client='client/wallet-registrations';admin='admin/wallet-registrations';page='?after=&limit=20'
call(client,'o',expected=400)
call(admin,'j',expected=400)
call(client+'?after=', 'o',expected=400)
call(admin+'?after=&limit=21','j',expected=400)
v={'wallet_ref':'registration-one','asset':'USDT_TRON','public_key':pub,'case_ref':'order-case'}
call(client,None,v,expected=401)
for h in ('a','n','s','t','j','f'):call(client,h,v,expected=403)
call(client,'o',{**v,'private_key':'not-a-key'},expected=400)
call(client,'o',{**v,'public_key':'00'*32},expected=400)
# Real crafted low-order and noncanonical public points are denied at admission.
call(client,'o',{**v,'public_key':'01'+'00'*31},expected=400)
call(client,'o',{**v,'public_key':'ee'+'ff'*30+'7f'},expected=400)

call(client,'o',{**v,'asset':'USD'},expected=400)
call(client,'o',{**v,'case_ref':'case-adverse'},expected=403)
call(client,'o',v,expected=403,extra={'Sec-Fetch-Site':'cross-site'})
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    first,second=pool.map(lambda _:call(client,'o',v),range(2))
assert first==second=={'wallet_ref':'registration-one','status':'PENDING_PROOF','mode':'LAB_ONLY'}
assert sql("SELECT count(*) FROM portal.wallet_registration WHERE wallet_ref='registration-one'")=='1'
call(client,'o',{**v,'asset':'USDT_ETHEREUM'},expected=409)
assert sql("SELECT count(*) FROM settlement.wallet WHERE wallet_ref='registration-one'")=='0'
# Reproduce an already-persisted pending weak-key registration in the isolated
# fixture to verify that the upgraded proof route itself fails closed.
sql("INSERT INTO portal.wallet_registration(tenant_id,wallet_ref,asset,public_key,case_ref,requested_by,assessment_id) SELECT tenant_id,'registration-weak-legacy',asset,decode('01'||repeat('00',31),'hex'),case_ref,requested_by,assessment_id FROM portal.wallet_registration WHERE wallet_ref='registration-one'")
weak=client+'/registration-weak-legacy/'
wc=call(weak+'challenge','o',{})
forged=base64.urlsafe_b64encode(bytes.fromhex('01'+'00'*63)).decode().rstrip('=')
call(weak+'proof','o',{'nonce':wc['nonce'],'signature':forged},expected=422)
assert sql("SELECT count(*) FROM portal.wallet_registration_proof WHERE wallet_ref='registration-weak-legacy'")=='0'
call(admin+'/registration-weak-legacy/decision','j',{'decision':'APPROVE'},expected=403)
call(admin+'/registration-weak-legacy/decision','j',{'decision':'REJECT'})
assert sql("SELECT count(*) FROM settlement.wallet WHERE wallet_ref='registration-weak-legacy'")=='0'
print('PASS weak and noncanonical keys rejected by admission and historical weak key proof rejected over HTTP',flush=True)

decision=admin+'/registration-one/decision'
for h in ('a','o','f','k','m'):call(decision,h,{'decision':'APPROVE'},expected=403)
call(decision,'j',{'decision':'APPROVE'},expected=403)
call(admin+page,'o',expected=403);call(client+page,'j',expected=403);call(admin+page,'m',expected=403)
assert call(admin+page,'k')['items']==[]
items=[w for w in call(client+page,'o')['items'] if w['wallet_ref']=='registration-one'];assert items[0]['status']=='PENDING_PROOF' and items[0]['can_prove'] is True
assert items[0]['fingerprint']==hashlib.sha256(bytes.fromhex(pub)).hexdigest()
assert 'public_key' not in items[0]
assert not any(x['wallet_ref']=='registration-one' for x in call('client/quote-options','o')['wallets'])
path=client+'/registration-one/'
ch=call(path+'challenge','o',{})
assert ':USDT_TRON:order-case:'+items[0]['fingerprint']+':' in ch['message']
proof={'nonce':ch['nonce'],'signature':sign(k,ch['message'])}
call(path+'proof','a',proof,expected=403)
call(path+'proof','o',{**proof,'signature':sign(other,ch['message'])},expected=422)
call(path+'proof','o',{**proof,'signature':sign(k,ch['message'].replace('USDT_TRON','USDT_ETHEREUM'))},expected=422)
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    result=list(pool.map(lambda _:call(path+'proof','o',proof,expected=(200,409)),range(2)))
assert sorted(x.get('status',x.get('code')) for x in result)==['CONFLICT','PENDING_REVIEW']
assert not any(x['wallet_ref']=='registration-one' for x in call('client/quote-options','o')['wallets'])
assert next(w for w in call(admin+page,'j')['items'] if w['wallet_ref']=='registration-one')['status']=='PENDING_REVIEW'
assert call(decision,'j',{'decision':'APPROVE'})=={'wallet_ref':'registration-one','status':'ADMITTED_LAB','mode':'LAB_ONLY'}
assert call(decision,'j',{'decision':'APPROVE'})['status']=='ADMITTED_LAB'
call(decision,'j',{'decision':'REJECT'},expected=409)
assert sql("SELECT count(*) FROM portal.wallet_registration_decision WHERE wallet_ref='registration-one'")=='1'
assert any(x['wallet_ref']=='registration-one' and x['status']=='LAB_KEY_VERIFIED' for x in call('client/wallets?after=&limit=20','a')['items'])
assert any(x['wallet_ref']=='registration-one' for x in call('client/quote-options','o')['wallets'])
print('PASS proposal is not allowlisted until real external signature and distinct compliance review with fresh MFA; replay, network, wrong key, tenant and role negatives',flush=True)
# Rejection is immutable and never creates an allowlist row.
v2={**v,'wallet_ref':'registration-reject'}
call(client,'o',v2);call(admin+'/registration-reject/decision','j',{'decision':'REJECT'})
call(client+'/registration-reject/challenge','o',{},expected=403)
call(admin+'/registration-reject/decision','j',{'decision':'APPROVE'},expected=409)
assert sql("SELECT count(*) FROM settlement.wallet WHERE wallet_ref='registration-reject'")=='0'
# A distinct synthetic KYB case can turn adverse while a proof awaits review
# without poisoning the canonical order-case used by subsequent regressions.
def assessment(verdict):
    doc={'organization':'CLEAR','beneficiaries':'CLEAR','sanctions':verdict,'source_of_funds':'CLEAR'}
    return sql("SET SESSION AUTHORIZATION lab_source_a; SELECT compliance.record_synthetic('registration-case','"+json.dumps(doc)+"','USD','100000000',clock_timestamp(),clock_timestamp()+interval '1 hour')")
aid=assessment('CLEAR')
sql("SET SESSION AUTHORIZATION lab_review_a; SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',"+aid+",'APPROVE')")
v3={**v,'wallet_ref':'registration-adverse','case_ref':'registration-case'}
call(client,'o',v3);path3=client+'/registration-adverse/'
ch3=call(path3+'challenge','o',{})
call(path3+'proof','o',{'nonce':ch3['nonce'],'signature':sign(k,ch3['message'])})
assessment('ADVERSE')
call(admin+'/registration-adverse/decision','j',{'decision':'APPROVE'},expected=403)
assert sql("SELECT count(*) FROM settlement.wallet WHERE wallet_ref='registration-adverse'")=='0'
call('client/wallets/registration-one/revoke','a',{})
assert not any(x['wallet_ref']=='registration-one' for x in call('client/quote-options','o')['wallets'])
print('PASS rejection, adverse KYB at decision time, revocation exclusion and no new funds',flush=True)
print('PASS wallet registration HTTP responses:',count,'new schema validations:',schema_count,flush=True)

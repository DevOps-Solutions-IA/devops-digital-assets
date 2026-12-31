#!/usr/bin/env python3
import base64, concurrent.futures, json, os, subprocess, urllib.request, urllib.error
from pathlib import Path
from jsonschema import Draft202012Validator
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding,PublicFormat
root=Path.cwd()
assert (root/'scripts/projectctl.py').is_file() and (root/'governance/PROJECT.json').is_file()
assert Path(os.environ['PGHOST']).resolve().is_relative_to(root/'target')
url='http://127.0.0.1:55502'
opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
count=0
spec=json.loads((root/'contracts/frontend-portal-wallets-v1.json').read_text())
def sql(q):
    return subprocess.check_output(['/usr/lib/postgresql/18/bin/psql','-X','-qAt','-v','ON_ERROR_STOP=1','-c',q],text=True,timeout=8).strip()
def call(path,h=None,data=None,expected=200,origin=url,extra=None):
    global count
    headers={'Origin':origin,**(extra or {})}
    if h:headers['Cookie']='dda_web='+h*43
    if data is not None:headers['Content-Type']='application/json'
    request=urllib.request.Request(url+'/portal-api/client/'+path,data=json.dumps(data).encode() if data is not None else None,headers=headers)
    try:response=opener.open(request,timeout=22)
    except urllib.error.HTTPError as exc:response=exc
    with response:
        obj=json.loads(response.read()); status=response.status
        assert response.headers.get('Cache-Control')=='no-store'
    assert status in (expected if isinstance(expected,tuple) else (expected,)),(path,status,expected,obj.get('code'))
    pattern=path.split('?')[0]
    if pattern.startswith('wallets/'):pattern='wallets/{wallet_ref}/'+pattern.split('/')[-1]
    if pattern.startswith('orders/'):pattern='orders/{order_id}/funding'
    endpoint=spec['paths']['/portal-api/client/'+pattern]['post' if data is not None else 'get']
    schema=endpoint['responses'][str(status)]['content']['application/json']['schema']
    Draft202012Validator({**schema,'components':spec['components']}).validate(obj)
    count+=1
    return obj
def pub(k): return k.public_key().public_bytes(Encoding.Raw,PublicFormat.Raw).hex()
def sign(k,m): return base64.urlsafe_b64encode(k.sign(m.encode())).decode().rstrip('=')
k=Ed25519PrivateKey.generate(); other=Ed25519PrivateKey.generate()
sql("INSERT INTO settlement.wallet VALUES ('a','u03c-verified','USDT_TRON',decode('%s','hex')),('a','u03c-expired','USDT_ETHEREUM',decode('%s','hex')),('b','u03c-verified','USDC_ETHEREUM',decode('%s','hex'))"%(pub(k),pub(k),pub(other)))
page='wallets?after=&limit=20'
call(page,expected=401); call(page,'f',expected=403); call(page,'r',expected=401); call(page,'x',expected=401)
call(page,'a',origin='http://127.0.0.1:9999',expected=403)
call(page,'a',extra={'Authorization':'Bearer synthetic'},expected=400)
call('wallets?after=&limit=21','a',expected=400)
call('wallets?after=&limit=20&tenant=b','a',expected=400)
a=call(page,'a'); b=call(page,'b'); assert a['mode']==b['mode']=='LAB_ONLY'
assert {'wallet_ref':'u03c-verified','asset':'USDT_TRON','status':'ALLOWLISTED'} in a['items']
assert b['items']==[{'wallet_ref':'u03c-verified','asset':'USDC_ETHEREUM','status':'ALLOWLISTED'}]
assert len(call('wallets?after=&limit=1','t')['items'])==1
path='wallets/u03c-verified/'
for h in ('t','s','n','f'):call(path+'challenge',h,{},expected=403)
call(path+'challenge','o',{'asset':'USDC_ETHEREUM'},expected=400)
call(path+'challenge','o',{},expected=403,extra={'Sec-Fetch-Site':'cross-site'})
call('wallets/missing/challenge','o',{},expected=403)
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    first,second=pool.map(lambda _:call(path+'challenge','o',{}),range(2))
assert first==second and first['mode']=='LAB_ONLY' and ':USDT_TRON:' in first['message']
assert set(first)=={'nonce','expires_at','message','mode'}
proof={'nonce':first['nonce'],'signature':sign(k,first['message'])}
call(path+'proof','a',proof,expected=403); call(path+'proof','b',proof,expected=403)
call(path+'proof','o',{**proof,'signature':sign(other,first['message'])},expected=422)
call(path+'proof','o',{**proof,'signature':sign(k,first['message'].replace('USDT_TRON','USDT_ETHEREUM'))},expected=422)
assert sql('SELECT count(*) FROM portal.wallet_attestation')=='0'
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    results=list(pool.map(lambda _:call(path+'proof','o',proof,expected=(200,409)),range(2)))
assert sorted(x.get('status',x.get('code')) for x in results)==['CONFLICT','LAB_KEY_VERIFIED']
call(path+'proof','o',proof,expected=409)
call(path+'challenge','o',{},expected=409)
assert sql('SELECT count(*) FROM portal.wallet_attestation')=='1'
assert any(x['status']=='LAB_KEY_VERIFIED' and x['wallet_ref']=='u03c-verified' for x in call(page,'a')['items'])
# Historical allowlist rows can contain weak points because the previous SQL
# only excluded an all-zero key. Exercise the real verifier without editing history.
identity='01'+'00'*31
sql("INSERT INTO settlement.wallet VALUES ('a','u03c-weak-legacy','USDT_TRON',decode('%s','hex'))"%identity)
weak='wallets/u03c-weak-legacy/'
wc=call(weak+'challenge','o',{})
forged=base64.urlsafe_b64encode(bytes.fromhex('01'+'00'*63)).decode().rstrip('=')
call(weak+'proof','o',{'nonce':wc['nonce'],'signature':forged},expected=422)
assert sql("SELECT count(*) FROM portal.wallet_attestation a JOIN portal.wallet_challenge c USING(nonce) WHERE c.wallet_ref='u03c-weak-legacy'")=='0'
call(weak+'revoke','a',{})
print('PASS historical weak public key cannot authorize a proof over HTTP; no attestation persisted',flush=True)
print('PASS wallet key challenge persisted, server nonce, network binding, concurrent issuance, wrong key/session/tenant and replay',flush=True)
expiry='wallets/u03c-expired/'
# Create an already-expired challenge in the isolated fixture; immutable history remains intact.
sql("INSERT INTO portal.wallet_challenge(tenant_id,wallet_ref,nonce,handle_hash,expires_at) VALUES('a','u03c-expired',repeat('z',43),sha256(convert_to(repeat('o',43),'UTF8')),1)")
call(expiry+'proof','o',{'nonce':'z'*43,'signature':sign(k,'expired')},expected=403)
call(path+'revoke','o',{},expected=403)
call(path+'revoke','s',{},expected=403)
assert call(path+'revoke','a',{})=={'status':'REVOKED','mode':'LAB_ONLY'}
assert call(path+'revoke','a',{})=={'status':'REVOKED','mode':'LAB_ONLY'}
call(path+'challenge','o',{},expected=403)
assert sql("SELECT count(*) FROM portal.wallet_revocation_actor WHERE wallet_ref='u03c-verified'")=='1'
assert any(x['status']=='REVOKED' and x['wallet_ref']=='u03c-verified' for x in call(page,'a')['items'])
assert call(page,'b')['items'][0]['status']=='ALLOWLISTED'
pending=call(expiry+'challenge','o',{})
call(expiry+'revoke','a',{})
call(expiry+'proof','o',{'nonce':pending['nonce'],'signature':sign(k,pending['message'])},expected=403)
print('PASS expired proof, MFA/role revocation, idempotent revoke, pending-proof revocation, tenant isolation and immutable audit',flush=True)
oid=sql("SELECT order_id FROM orders.approved_order WHERE tenant_id='a' AND quote_id='portal-a-1'")
fund='orders/'+oid+'/funding'
for h in ('o','t','s','b'):call(fund,h,expected=403)
funding=call(fund,'a')
assert funding['order_id']==oid and funding['principal_units']=='10000' and funding['total_units']=='10000' and funding['reference'] is None
assert funding['transfer_allowed'] is False and funding['mode']=='LAB_ONLY' and funding['order_proof_active'] is False
sql("SET SESSION AUTHORIZATION lab_bank_observer; SELECT settlement.bind_funding("+oid+",'u03c-synthetic-reference')")
assert call(fund,'a')['reference']=='u03c-synthetic-reference'
assert sql("SELECT count(*) FROM settlement.bank_event WHERE reference='u03c-synthetic-reference'")=='0'
print('PASS approved-order exact funding projection, canonical bank reference, no browser bank event, cross-tenant denial',flush=True)
print('PASS HTTP responses:',count,flush=True)

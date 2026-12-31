#!/usr/bin/env python3
import base64,concurrent.futures,json,os,subprocess,urllib.request,urllib.error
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
schema_count=0
spec=json.loads((root/'contracts/frontend-portal-order-wallet-v1.json').read_text())
def sql(q):
    return subprocess.check_output(['/usr/lib/postgresql/18/bin/psql','-X','-qAt','-v','ON_ERROR_STOP=1','-c',q],text=True,timeout=8).strip()
def call(path,h=None,data=None,expected=200,key=None,extra=None):
    global count,schema_count
    headers={'Origin':url,**(extra or {})}
    if h:headers['Cookie']='dda_web='+h*43
    if data is not None:headers['Content-Type']='application/json'
    if key:headers['Idempotency-Key']=key
    request=urllib.request.Request(url+'/portal-api/client/'+path,data=json.dumps(data).encode() if data is not None else None,headers=headers)
    try:response=opener.open(request,timeout=22)
    except urllib.error.HTTPError as exc:response=exc
    with response:
        obj=json.loads(response.read()); status=response.status
        assert response.headers.get('Cache-Control')=='no-store'
    assert status in (expected if isinstance(expected,tuple) else (expected,)),(path,status,expected,obj.get('code'))
    if '/wallet/' in path and path.startswith('orders/'):
        pattern='/portal-api/client/orders/{order_id}/wallet/'+path.split('/')[-1]
        schema=spec['paths'][pattern]['post']['responses'][str(status)]['content']['application/json']['schema']
        Draft202012Validator({**schema,'components':spec['components']}).validate(obj)
        schema_count+=1
    count+=1
    return obj
def pub(k):return k.public_key().public_bytes(Encoding.Raw,PublicFormat.Raw).hex()
def b64(b):return base64.urlsafe_b64encode(b).decode().rstrip('=')
def un64(s):return base64.urlsafe_b64decode(s+'='*((-len(s))%4))
k=Ed25519PrivateKey.generate();other=Ed25519PrivateKey.generate()
sql("INSERT INTO settlement.wallet VALUES ('a','order-proof-wallet','USDT_TRON',decode('%s','hex')),('a','order-revoke-wallet','USDT_TRON',decode('%s','hex'))"%(pub(k),pub(k)))
def approved(w,suffix):
    req={'principal':{'asset':'USD','minor_units':'100000000'},'target_asset':'USDT_TRON','case_ref':'order-case','wallet_ref':w}
    q=call('quotes','o',req,expected=201,key='orderproof-rfq-'+suffix)
    terms={'terms_hash':q['terms_hash']}
    call('quotes/'+q['quote_id']+'/accept','o',terms)
    oid=call('quotes/'+q['quote_id']+'/approve','a',terms,expected=201,key='orderproof-approve-'+suffix)['order_id']
    return q,oid
q,oid=approved('order-proof-wallet','one')
q2,oid2=approved('order-proof-wallet','two')
q3,oid3=approved('order-revoke-wallet','three')
path='orders/'+oid+'/wallet/'
call(path+'challenge',data={},expected=401)
for h in ('o','s','t','b','f'):call(path+'challenge',h,{},expected=403)
call(path+'challenge','a',{'wallet_ref':'other'},expected=400)
call(path+'challenge','a',{},expected=403,extra={'Sec-Fetch-Site':'cross-site'})
call('orders/9223372036854775807/wallet/challenge','a',{},expected=403)
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    first,second=pool.map(lambda _:call(path+'challenge','a',{}),range(2))
assert first==second and first['mode']=='LAB_ONLY' and first['transfer_allowed'] is False and first['order_id']==oid
wire=un64(first['signing_bytes'])
prefix=b'DDA_LAB_ORDER_PROOF_V1'+bytes([0])+q['terms_hash'].encode()
assert wire.startswith(prefix)
intent=json.loads(wire[len(prefix):])
assert intent=={'schema':'DDA_LAB_WALLET_INTENT_V1','tenant':'a','wallet':'order-proof-wallet','quote':q['quote_id'],'nonce':first['nonce'],'asset':'USDT_TRON','units':q['delivery']['minor_units'],'expires_at':first['expires_at']}
assert first['expires_at']<=q['expires_at']
proof={'nonce':first['nonce'],'signature':b64(k.sign(wire))}
call('orders/'+oid2+'/wallet/proof','a',proof,expected=403)
call(path+'proof','b',proof,expected=403)
call(path+'proof','s',proof,expected=403)
call(path+'proof','a',{**proof,'signature':b64(other.sign(wire))},expected=422)
for changed in (wire.replace(b'USDT_TRON',b'USDT_ETHEREUM'),wire.replace(q['terms_hash'].encode(),b'f'*64),wire.replace(intent['units'].encode(),b'1',1)):
    assert changed!=wire
    call(path+'proof','a',{**proof,'signature':b64(k.sign(changed))},expected=422)
assert sql('SELECT count(*) FROM settlement.wallet_proof WHERE order_id='+oid)=='0'
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    result=list(pool.map(lambda _:call(path+'proof','a',proof,expected=(200,409)),range(2)))
assert sorted(x.get('status',x.get('code')) for x in result)==['CONFLICT','LAB_ORDER_AUTHORIZED']
assert sql('SELECT count(*) FROM settlement.wallet_proof WHERE order_id='+oid)=='1'
assert sql('SELECT count(*) FROM portal.order_wallet_actor WHERE order_id='+oid)=='1'
assert call('orders/'+oid+'/funding','a')['order_proof_active'] is True
call(path+'challenge','a',{},expected=409)
call(path+'proof','a',proof,expected=409)
print('PASS approved order exact canonical F01 Ed25519 proof, binding quote/terms/amount/asset/network, concurrent replay, cross-order/tenant and MFA denial',flush=True)
# Already-issued challenge becomes unusable upon wallet revocation.
path3='orders/'+oid3+'/wallet/'
ch3=call(path3+'challenge','a',{})
pr3={'nonce':ch3['nonce'],'signature':b64(k.sign(un64(ch3['signing_bytes'])))}
call('wallets/order-revoke-wallet/revoke','a',{})
call(path3+'proof','a',pr3,expected=403)
assert sql('SELECT count(*) FROM settlement.wallet_proof WHERE order_id='+oid3)=='0'
# More recent adverse KYB invalidates an existing challenge.
path2='orders/'+oid2+'/wallet/'
sql("INSERT INTO portal.order_wallet_challenge(tenant_id,order_id,nonce,handle_hash,expires_at) VALUES('a',"+oid2+",repeat('z',43),sha256(convert_to(repeat('a',43),'UTF8')),1)")
call(path2+'proof','a',{'nonce':'z'*43,'signature':b64(k.sign(b'expired'))},expected=403)
ch2=call(path2+'challenge','a',{})
pr2={'nonce':ch2['nonce'],'signature':b64(k.sign(un64(ch2['signing_bytes'])))}
sql("SET SESSION AUTHORIZATION lab_source_a; SELECT compliance.record_synthetic('order-case','{\"organization\":\"CLEAR\",\"beneficiaries\":\"CLEAR\",\"sanctions\":\"ADVERSE\",\"source_of_funds\":\"CLEAR\"}','USD','100000000',clock_timestamp(),clock_timestamp()+interval '1 hour')")
call(path2+'proof','a',pr2,expected=403)
assert sql("SELECT count(*) FROM settlement.wallet_proof WHERE order_id IN ("+oid2+','+oid3+")")=='0'
assert sql("SELECT count(*) FROM settlement.funding WHERE order_id IN ("+oid+','+oid2+','+oid3+")")=='0'
assert sql("SELECT count(*) FROM settlement.attempt WHERE order_id IN ("+oid+','+oid2+','+oid3+")")=='0'
print('PASS post-issuance revocation and adverse KYB deny proof; no funding or settlement attempts',flush=True)
print('PASS order-specific HTTP responses:',count,'new schema validations:',schema_count,flush=True)

"""Exercise the compiled Rust verifier using genuinely independent local signers.
No RPC requests, financial operations, personal keys or retained addresses."""
from pathlib import Path
import os, subprocess, tempfile, secrets, hashlib, json, re, time
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
root=Path.cwd()
assert (root/'scripts/projectctl.py').is_file() and (root/'governance/PROJECT.json').is_file()
cast='/home/wundah/.foundry/bin/cast'
probe=root/'target/release/examples/native_wallet_probe'
alphabet='123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz'
def base58(data):
    n=int.from_bytes(data,'big');s=''
    while n:
        n,r=divmod(n,58);s=alphabet[r]+s
    return '1'*(len(data)-len(data.lstrip(b'\0')))+s
def run(*args,env=None):
    p=subprocess.run([cast,*args],capture_output=True,text=True,timeout=45,env=env)
    assert p.returncode==0, ('cast failure',args[0],p.returncode)
    return p.stdout.strip()
def cli(data):
    p=subprocess.run([str(probe)],input=data if isinstance(data,str) else json.dumps(data),capture_output=True,text=True,timeout=10)
    assert p.returncode==0,'probe failure'
    return json.loads(p.stdout)
def verify(c,s,now):
    return cli(dict(challenge=c,signature=s,now=now))=={'valid':True}
n=0
def check(label,ok):
    global n
    assert ok,label
    n+=1
    print('PASS '+label,flush=True)
def msg(c,now):
    actual=cli(dict(challenge=c,now=now))['message']
    independent=('DevOps Digital Assets - native wallet control v1\n'
       'Domain: http://127.0.0.1:55502\n'
       'Purpose: prove key control only; no transaction, transfer, token approval or financial authorization.\n'
       'Environment: isolated laboratory\n'
       f"Organization: {c['tenant']}\nWallet reference: {c['wallet_ref']}\nCompliance case: {c['case_ref']}\n"
       f"Network: {c['chain_id']}\nAccount: {c['address']}\nNonce: {c['nonce']}\nExpires at Unix seconds: {c['expires_at']}")
    assert actual==independent
    return actual
def challenge(chain,address,now):
    return dict(tenant='interop-tenant',wallet_ref='interop-wallet',case_ref='interop-case',chain_id=chain,address=address,nonce=secrets.token_urlsafe(32),expires_at=now+150)
def negatives(c,s,now):
    for field,value in [('nonce',secrets.token_urlsafe(32)),('tenant','other-tenant'),('wallet_ref','other-wallet'),('case_ref','other-case')]:
        check(c['chain_id']+' changed '+field+' rejected',not verify(dict(c,**{field:value}),s,now))
    check(c['chain_id']+' expired rejected',not verify(c,s,c['expires_at']))
    check(c['chain_id']+' malformed signature rejected',not verify(c,s[:-2],now))
evm=['eip155:'+c for c in ['1','137','56','42161','10','8453','43114','11155111']]
tron=['tron:'+c for c in ['0x2b6653dc','0x94a9059e','0xcd8690dc']]
sol=['solana:'+c for c in ['5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp','EtWTRABZaYq6iMfeYKouRu166VU2xqa1','4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z']]
check('exact explicit capability registry',cli('networks')==evm+tron+sol)
print(run('--version').splitlines()[0],flush=True)
os.umask(0o077)
with tempfile.TemporaryDirectory(prefix='dda-native-interop-',dir=root/'target') as temp:
    t=Path(temp);pw=t/'pw';password=secrets.token_urlsafe(48);pw.write_text(password)
    env={**os.environ,'CAST_PASSWORD':password}
    run('wallet','new',str(t),'dda-proof-only',env=env)
    key=t/'dda-proof-only';assert key.is_file()
    address=run('wallet','address','--keystore',str(key),'--password-file',str(pw)).lower()
    assert re.fullmatch(r'0x[0-9a-f]{40}',address)
    payload=b'\x41'+bytes.fromhex(address[2:])
    tron_address=base58(payload+hashlib.sha256(hashlib.sha256(payload).digest()).digest()[:4])
    for chain in evm+tron:
        now=int(time.time())
        c=challenge(chain,tron_address if chain in tron else address,now)
        m=msg(c,now)
        raw=chain in tron
        if raw:
            b=m.encode();m=run('keccak','0x'+(b'\x19TRON Signed Message:\n'+str(len(b)).encode()+b).hex())
        sig=run('wallet','sign','--keystore',str(key),'--password-file',str(pw),*(('--no-hash',) if raw else ()),m)
        assert re.fullmatch(r'0x[0-9a-fA-F]{130}',sig)
        sig=sig[2:]
        check(chain+' independent real signature accepted',verify(c,sig,now))
        group=tron if raw else evm
        other=group[(group.index(chain)+1)%len(group)]
        check(chain+' cross-network replay rejected',not verify(dict(c,chain_id=other),sig,now))
        check(chain+' unsupported recovery identifier rejected',not verify(c,sig[:-2]+'25',now))
        negatives(c,sig,now)
    check('unknown network rejected',not verify(dict(c,chain_id='eip155:999999'),sig,now))
key=Ed25519PrivateKey.generate()
pub=key.public_key().public_bytes(Encoding.Raw,PublicFormat.Raw)
for chain in sol:
    now=int(time.time());c=challenge(chain,base58(pub),now)
    sig=key.sign(msg(c,now).encode()).hex()
    check(chain+' independent real signature accepted',verify(c,sig,now))
    other=sol[(sol.index(chain)+1)%len(sol)]
    check(chain+' cross-cluster replay rejected',not verify(dict(c,chain_id=other),sig,now))
    negatives(c,sig,now)
    wrong=Ed25519PrivateKey.generate().public_key().public_bytes(Encoding.Raw,PublicFormat.Raw)
    check(chain+' wrong address rejected',not verify(dict(c,address=base58(wrong)),sig,now))
    check(chain+' small-order key forgery rejected',not verify(dict(c,address=base58(b'\x01'+b'\0'*31)),(b'\x01'+b'\0'*63).hex(),now))
print('TOTAL_NATIVE_INTEROPERABILITY_CHECKS',n,flush=True)
print('No private keys, addresses, or signatures retained. Offline control only; no chain state, transaction or funds.',flush=True)

from pathlib import Path
import os, subprocess, tempfile, secrets, hashlib, json, re
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey,Ed25519PublicKey
from cryptography.hazmat.primitives.serialization import Encoding,PublicFormat
from cryptography.exceptions import InvalidSignature
root=Path.cwd()
assert (root/'scripts/projectctl.py').is_file() and (root/'governance/PROJECT.json').is_file()
cast='/home/wundah/.foundry/bin/cast'
alphabet='123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz'
def base58(data):
    n=int.from_bytes(data,'big');s=''
    while n:
        n,r=divmod(n,58);s=alphabet[r]+s
    return '1'*(len(data)-len(data.lstrip(b'\0')))+s
def un58(value):
    n=0
    for c in value:n=n*58+alphabet.index(c)
    return b'\0'*(len(value)-len(value.lstrip('1')))+n.to_bytes((n.bit_length()+7)//8,'big')
def sh(b):return hashlib.sha256(b).digest()
def checksum(b):return sh(sh(b))[:4]
def run(*args,expected=True,env=None):
    p=subprocess.run([cast,*args],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,timeout=30,env=env)
    if (p.returncode==0)!=expected:raise RuntimeError('unexpected tool exit for '+args[0]+' '+(args[1] if len(args)>1 else '')+' exit '+str(p.returncode))
    return p.stdout.strip()
count=0
def check(name,condition):
    global count
    assert condition,name
    count+=1
    print('PASS '+name,flush=True)
def message(chain,addr,nonce):
    return 'DevOps Digital Assets - wallet control laboratory\nChain: '+chain+'\nAddress: '+addr+'\nNonce: '+nonce+'\nPurpose: control proof only; no transaction or transfer authorization.'
def tron_digest(m):
    b=m.encode('utf-8'); pre=b'\x19TRON Signed Message:\n'+str(len(b)).encode()+b
    result=run('keccak','0x'+pre.hex())
    assert re.fullmatch(r'0x[0-9a-fA-F]{64}',result)
    return result
print('LAB ONLY; generated disposable keypairs; offline; NO funds, transactions, RPC or providers',flush=True)
print(run('--version').splitlines()[0],flush=True)
os.umask(0o077)
with tempfile.TemporaryDirectory(prefix='dda-native-keys-',dir=root/'target') as temp:
    t=Path(temp);password=secrets.token_urlsafe(48);pw=t/'pw';pw.write_text(password)
    env={**os.environ,'CAST_PASSWORD':password}
    run('wallet','new',str(t),'dda-proof-only',env=env)
    key=t/'dda-proof-only';assert key.is_file()
    address=run('wallet','address','--keystore',str(key),'--password-file',str(pw))
    assert re.fullmatch(r'0x[0-9a-fA-F]{40}',address)
    def sign(m,raw=False):
        return run('wallet','sign','--keystore',str(key),'--password-file',str(pw),*(('--no-hash',) if raw else ()),m)
    def verify(m,s,raw=False,expected=True,addr=address):
        run('wallet','verify','--address',addr,*(('--no-hash',) if raw else ()),m,s,expected=expected)
    n=secrets.token_hex(16)
    for label,chain in [('Ethereum','eip155:1'),('Polygon','eip155:137'),('BNB Smart Chain','eip155:56'),('Arbitrum One','eip155:42161'),('Optimism','eip155:10'),('Base','eip155:8453'),('Avalanche C-Chain','eip155:43114')]:
        m=message(chain,address,n);sig=sign(m)
        verify(m,sig)
        check(label+' EIP-191 message signature bound to chain identifier',True)
        verify(message(chain+'-changed',address,n),sig,expected=False)
        check(label+' altered chain denied',True)
    payload=b'\x41'+bytes.fromhex(address[2:])
    tron=base58(payload+checksum(payload));dec=un58(tron)
    check('TRON native Base58Check address derived and checksum verified',len(dec)==25 and dec[:21]==payload and dec[-4:]==checksum(dec[:21]) and tron.startswith('T'))
    m=message('tron-mainnet',tron,n);digest=tron_digest(m);s=sign(digest,True)
    verify(digest,s,True)
    check('TRON TIP-191 V2 recoverable signature (native prefix and digest)',True)
    verify(tron_digest(message('tron-shasta',tron,n)),s,True,False)
    check('TRON network substitution denied',True)
    verify(m,s,False,False)
    check('TRON signature cannot pass Ethereum EIP-191 message validation',True)
    verify(tron_digest(m+'!'),s,True,False)
    check('TRON altered challenge denied',True)
k=Ed25519PrivateKey.generate()
pub=k.public_key().public_bytes(Encoding.Raw,PublicFormat.Raw)
sol=base58(pub)
check('Solana native Base58 public-address round trip',len(pub)==32 and 32<=len(sol)<=44 and un58(sol)==pub)
m=message('solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp',sol,secrets.token_hex(16)).encode()
sig=k.sign(m)
Ed25519PublicKey.from_public_bytes(un58(sol)).verify(sig,m)
check('Solana actual Ed25519 signature verified using decoded native address',True)
for label,wrong in [('tampered challenge',m+b'!'),('different cluster',m.replace(b'5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp',b'EtWTRABZaYq6iMfeYKouRu166VU2xqa1'))]:
    try:Ed25519PublicKey.from_public_bytes(un58(sol)).verify(sig,wrong)
    except InvalidSignature:check('Solana '+label+' denied',True)
    else:raise RuntimeError('unexpected signature acceptance')
print('TOTAL_NATIVE_PROTOCOL_CHECKS',count,flush=True)
print('No user keys or addresses retained; no transaction signed; no funds broadcast. Offline protocol feasibility only; not portal or chain-state acceptance.',flush=True)

"""Ephemeral synthetic RS256 fixtures; private keys never persisted or logged."""
import base64,json,os,pathlib,subprocess,tempfile,time
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding
def b64(b):return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def int_b64(n):return b64(n.to_bytes((n.bit_length()+7)//8,"big"))
key=rsa.generate_private_key(public_exponent=65537,key_size=2048)
other=rsa.generate_private_key(public_exponent=65537,key_size=2048)
now=int(time.time())
issuer="https://issuer.local.invalid";aud="dda-local-client";nonce="synthetic-nonce-0123456789"
base={"sub":"synthetic-subject","iss":issuer,"aud":aud,"iat":now-10,"exp":now+300,"nbf":now-10,"nonce":nonce,"auth_time":now-20,"amr":["pwd","mfa"]}
def sign(changes=None,signer=key,kid="local-test-key",alg="RS256"):
 claims={**base,**(changes or {})}
 msg=(b64(json.dumps({"alg":alg,"kid":kid},separators=(",",":")).encode())+"."+b64(json.dumps(claims,separators=(",",":")).encode())).encode()
 return msg.decode()+"."+b64(signer.sign(msg,padding.PKCS1v15(),hashes.SHA256()))
pub=key.public_key().public_numbers()
fixture={"issuer":issuer,"audience":aud,"nonce":nonce,"now":now,"n":int_b64(pub.n),"e":int_b64(pub.e),"valid":sign(),"wrong_signature":sign(signer=other),"wrong_issuer":sign({"iss":"https://other.invalid"}),"wrong_audience":sign({"aud":"other"}),"wrong_nonce":sign({"nonce":"different-nonce-1234"}),"wrong_kid":sign(kid="untrusted"),"expired":sign({"exp":now-1}),"future_nbf":sign({"nbf":now+60}),"wrong_azp":sign({"azp":"other"}),"wrong_algorithm":sign(alg="HS256"),"future_iat":sign({"iat":now+20}),"no_mfa":sign({"amr":["pwd"]}),"stale_mfa":sign({"auth_time":now-1000})}
rotated=other.public_key().public_numbers()
fixture.update(next_n=int_b64(rotated.n),next_e=int_b64(rotated.e),next_token=sign(signer=other,kid='next'),forged_next=sign(kid='next'))
with tempfile.TemporaryDirectory(prefix="oidc-signatures-",dir="target") as tmp:
 p=pathlib.Path(tmp)/"fixture.json";p.write_text(json.dumps(fixture));p.chmod(0o600)
 subprocess.run(["cargo","test","--locked","--offline","--test","oidc_signature","--","--ignored","--nocapture"],env={**os.environ,"DDA_OIDC_FIXTURE":str(p.resolve())},check=True)

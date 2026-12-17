"""Synthetic integration fixture. Output is captured privately by the test, never logged."""
import base64,json,sys,time
from cryptography.hazmat.primitives.asymmetric import rsa,padding
from cryptography.hazmat.primitives import hashes
def b64(b):return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def num(n):return b64(n.to_bytes((n.bit_length()+7)//8,"big"))
key=rsa.generate_private_key(public_exponent=65537,key_size=2048)
pub=key.public_key().public_numbers()
now=int(time.time())
def sign(subject):
 h={"alg":"RS256","kid":"local-test-key"}
 c={"sub":subject,"iss":"https://issuer.local.invalid","aud":"dda-local-client","iat":now,"exp":now+300,"nbf":now,"nonce":sys.argv[1],"auth_time":now,"amr":["pwd","mfa"]}
 msg=(b64(json.dumps(h).encode())+"."+b64(json.dumps(c).encode())).encode()
 return msg.decode()+"."+b64(key.sign(msg,padding.PKCS1v15(),hashes.SHA256()))
print(json.dumps({"n":num(pub.n),"e":num(pub.e),"token":sign("synthetic-subject"),"bad_subject":sign("not-bound")}))

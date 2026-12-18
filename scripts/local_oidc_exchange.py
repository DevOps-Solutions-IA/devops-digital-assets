"""Actual HTTP code exchange against an isolated OIDC library; synthetic login only."""
import os,base64
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
import sys,json,re,urllib.parse as u,requests
BASE='http://127.0.0.1:55486'
CALLBACK='http://127.0.0.1:55487/callback'
CLIENT='dda-local-client'
def request(s,method,url,**kwargs):
    assert url.startswith(BASE+'/'), 'unexpected URL'
    return s.request(method,url,timeout=5,allow_redirects=False,**kwargs)
def authorization(state,nonce,challenge):
    with requests.Session() as s:
        s.trust_env=False
        params={'client_id':CLIENT,'redirect_uri':CALLBACK,'response_type':'code','scope':'openid','state':state,'nonce':nonce,'code_challenge':challenge,'code_challenge_method':'S256','prompt':'login'}
        response=request(s,'GET',BASE+'/auth',params=params)
        for _ in range(15):
            if response.is_redirect:
                url=u.urljoin(BASE,response.headers['Location'])
                if url.startswith(CALLBACK+'?'):
                    q=u.parse_qs(u.urlsplit(url).query)
                    assert q.get('state')==[state] and 'code' in q and 'error' not in q
                    return q['code'][0]
                response=request(s,'GET',url)
            elif response.status_code==200 and '/interaction/' in response.url:
                info=response.json()
                form={'challenge':info['challenge']}
                if info['prompt']=='login':
                    form['password']=os.environ['DDA_PASSWORD']
                    if os.environ.get('DDA_MFA')=='1':
                        key=Ed25519PrivateKey.from_private_bytes(bytes.fromhex(os.environ['DDA_SECOND']))
                        form['proof']=base64.b64encode(key.sign(('DDA_LAB_LOGIN_V1:'+info['challenge']).encode())).decode()
                if info['prompt']=='login':
                    duplicated=list(form.items())+[('challenge',form['challenge'])]
                    assert request(s,'POST',response.url,data=duplicated,headers={'Origin':BASE}).status_code==403
                    invalid={**form,'proof':'invalid'}
                    assert request(s,'POST',response.url,data=invalid,headers={'Origin':BASE}).status_code==403
                    assert request(s,'POST',response.url,data=form,headers={'Origin':BASE}).status_code==403
                    info=request(s,'GET',response.url).json()
                    form['challenge']=info['challenge']
                    if 'proof' in form:
                        form['proof']=base64.b64encode(key.sign(('DDA_LAB_LOGIN_V1:'+info['challenge']).encode())).decode()
                response=request(s,'POST',response.url,data=form,headers={'Origin':BASE})
            else: raise RuntimeError('unexpected authorization response '+str(response.status_code))
        raise RuntimeError('authorization redirect limit')
def exchange(s,code,verifier):
    return request(s,'POST',BASE+'/token',data={'grant_type':'authorization_code','client_id':CLIENT,'redirect_uri':CALLBACK,'code':code,'code_verifier':verifier})
def main():
    payload=sys.stdin.buffer.read(4097)
    assert len(payload)<=4096 and len(sys.argv)==1
    q=json.loads(payload)
    assert set(q)=={"state","nonce","verifier","challenge"} and all(isinstance(v,str) and re.fullmatch(r"[A-Za-z0-9_-]{43,128}",v) for v in q.values())
    state,nonce,verifier,challenge=(q[k] for k in ("state","nonce","verifier","challenge"))
    with requests.Session() as s:
        s.trust_env=False
        discovery=request(s,'GET',BASE+'/.well-known/openid-configuration').json()
        assert discovery['issuer']==BASE and discovery['authorization_endpoint']==BASE+'/auth' and discovery['token_endpoint']==BASE+'/token' and discovery['jwks_uri']==BASE+'/jwks'
        assert 'S256' in discovery['code_challenge_methods_supported']
        keys=request(s,'GET',BASE+'/jwks').json()['keys']
        key=next(k for k in keys if k['kid']=='dda-ephemeral' and k['kty']=='RSA')
        with open(os.environ['DDA_PIN']) as pin:
            assert json.load(pin)=={k:key[k] for k in ('kid','n','e')}
        wrong=authorization(state,nonce,challenge)
        r=exchange(s,wrong,'x'*43)
        assert r.status_code==400 and r.json()['error']=='invalid_grant'
        if os.environ.get('DDA_MFA')=='1':
            import subprocess
            args=dict(client_id=CLIENT,redirect_uri=CALLBACK,response_type='code',scope='openid',state=state,nonce=nonce,code_challenge=challenge,code_challenge_method='S256',prompt='login')
            good=subprocess.run(['node','labs/oidc/browser.mjs'],input=json.dumps(args),text=True,capture_output=True,timeout=20,check=True).stdout
        else:
            good=authorization(state,nonce,challenge)
        r=exchange(s,good,verifier)
        assert r.status_code==200, 'valid exchange failed'
        token=r.json()['id_token']
        r=exchange(s,good,verifier)
        assert r.status_code==400 and r.json()['error']=='invalid_grant'
        print(json.dumps({'token':token,'n':key['n'],'e':key['e'],'kid':key['kid'],'state':state}))
if __name__=='__main__':main()

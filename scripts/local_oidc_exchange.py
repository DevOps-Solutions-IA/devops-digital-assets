"""Actual HTTP code exchange against an isolated OIDC library; synthetic login only."""
import sys,json,urllib.parse as u,requests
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
                # Development-only fixture: no real credentials and no real MFA.
                form={'prompt':'login','login':'synthetic-subject'} if 'name="login"' in response.text else {'prompt':'consent'}
                response=request(s,'POST',response.url,data=form)
            else: raise RuntimeError('unexpected authorization response '+str(response.status_code))
        raise RuntimeError('authorization redirect limit')
def exchange(s,code,verifier):
    return request(s,'POST',BASE+'/token',data={'grant_type':'authorization_code','client_id':CLIENT,'redirect_uri':CALLBACK,'code':code,'code_verifier':verifier})
def main():
    state,nonce,verifier,challenge=sys.argv[1:]
    with requests.Session() as s:
        s.trust_env=False
        discovery=request(s,'GET',BASE+'/.well-known/openid-configuration').json()
        assert discovery['issuer']==BASE and discovery['authorization_endpoint']==BASE+'/auth' and discovery['token_endpoint']==BASE+'/token' and discovery['jwks_uri']==BASE+'/jwks'
        assert 'S256' in discovery['code_challenge_methods_supported']
        keys=request(s,'GET',BASE+'/jwks').json()['keys']
        key=next(k for k in keys if k['kid']=='dda-ephemeral' and k['kty']=='RSA')
        wrong=authorization(state,nonce,challenge)
        r=exchange(s,wrong,'x'*43)
        assert r.status_code==400 and r.json()['error']=='invalid_grant'
        good=authorization(state,nonce,challenge)
        r=exchange(s,good,verifier)
        assert r.status_code==200, 'valid exchange failed'
        token=r.json()['id_token']
        r=exchange(s,good,verifier)
        assert r.status_code==400 and r.json()['error']=='invalid_grant'
        print(json.dumps({'token':token,'n':key['n'],'e':key['e'],'kid':key['kid'],'state':state}))
if __name__=='__main__':main()

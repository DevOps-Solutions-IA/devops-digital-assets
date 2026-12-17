// LOCAL_ONLY: independent standards library, synthetic development interaction only.
import { generateKeyPairSync } from 'node:crypto';
import { pathToFileURL } from 'node:url';
import path from 'node:path';
const modulePath=path.resolve('target/admission-f01-005/node_modules/oidc-provider/lib/index.js');
const {default:Provider}=await import(pathToFileURL(modulePath).href);
const issuer='http://127.0.0.1:55486';
const {privateKey}=generateKeyPairSync('rsa',{modulusLength:2048});
const key={...privateKey.export({format:'jwk'}),kid:'dda-ephemeral',use:'sig',alg:'RS256'};
const provider=new Provider(issuer,{
 clients:[{client_id:'dda-local-client',redirect_uris:['http://127.0.0.1:55487/callback'],response_types:['code'],grant_types:['authorization_code'],token_endpoint_auth_method:'none',id_token_signed_response_alg:'RS256'}],
 jwks:{keys:[key]},pkce:{required:()=>true},ttl:{IdToken:300,AuthorizationCode:60},
 features:{devInteractions:{enabled:true}},
 async findAccount(_ctx,id){if(id!=='synthetic-subject')return undefined;return {accountId:id,async claims(){return {sub:id}}};}
});
const server=provider.listen(55486,'127.0.0.1',()=>console.log('READY_LOCAL_SYNTHETIC'));
process.on('SIGTERM',()=>server.close(()=>process.exit(0)));

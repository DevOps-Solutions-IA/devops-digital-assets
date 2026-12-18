// LOCAL_ONLY: independent standards library, synthetic development interaction only.
import {createPublicKey,verify,randomBytes,createHash,timingSafeEqual,generateKeyPairSync} from 'node:crypto';
import { pathToFileURL } from 'node:url';
import path from 'node:path';
const modulePath=path.resolve('target/admission-f01-005/node_modules/oidc-provider/lib/index.js');
const {default:Provider}=await import(pathToFileURL(modulePath).href);
const issuer='http://127.0.0.1:55486';
const {privateKey}=generateKeyPairSync('rsa',{modulusLength:2048});
const key={...privateKey.export({format:'jwk'}),kid:'dda-ephemeral',use:'sig',alg:'RS256'};
const {createServer}=await import('node:http');
const {writeFileSync}=await import('node:fs');
const second=createPublicKey({key:Buffer.from(process.env.DDA_SECOND_PUBLIC,'base64'),format:'der',type:'spki'});
const passwordDigest=Buffer.from(process.env.DDA_PASSWORD_HASH,'hex');
writeFileSync(process.env.DDA_PIN,JSON.stringify({kid:key.kid,n:key.n,e:key.e}),{flag:'wx',mode:0o600});
const provider=new Provider(issuer,{
 clients:[{client_id:'dda-local-client',require_auth_time:true,redirect_uris:['http://127.0.0.1:55487/callback'],response_types:['code'],grant_types:['authorization_code'],token_endpoint_auth_method:'none',id_token_signed_response_alg:'RS256'}],
 jwks:{keys:[key]},pkce:{required:()=>true},ttl:{IdToken:300,AuthorizationCode:60},
 claims:{openid:['sub','amr','auth_time']},
 features:{devInteractions:{enabled:false}},
 cookies:{keys:[randomBytes(32).toString('hex')]},
 interactions:{url:(_ctx,i)=>'/interaction/'+i.uid},

 async findAccount(_ctx,id){if(id!=='synthetic-subject')return undefined;return {accountId:id,async claims(){return {sub:id}}};}
});

const handler=provider.callback();
const pending=new Map();
const server=createServer({maxHeaderSize:8192,headersTimeout:3000,requestTimeout:6000,keepAliveTimeout:1500,connectionsCheckingInterval:500},async(req,res)=>{
 const deny=()=>{res.writeHead(403);res.end();};
 if(req.headers.host!=='127.0.0.1:55486'||req.url.length>4096) return deny();
 if(!req.url.startsWith('/interaction/')) return handler(req,res);
 try {
  const {uid,prompt,params,session,grantId}=await provider.interactionDetails(req,res);
  if(req.url!=='/interaction/'+uid || params.client_id!=='dda-local-client') return deny();
  res.setHeader('Cache-Control','no-store');
  if(req.method==='GET'){
   for(const [id,entry] of pending)if(entry.until<=Date.now())pending.delete(id);
   if(!pending.has(uid)&&pending.size>=64)return deny();
   const challenge=randomBytes(32).toString('hex');
   pending.set(uid,{challenge,until:Date.now()+60000});
   res.setHeader('Content-Type','application/json');
   return res.end(JSON.stringify({challenge,prompt:prompt.name}));
  }
  if(req.method!=='POST'||req.headers.origin!==issuer||req.headers['content-type']!=='application/x-www-form-urlencoded')return deny();
  const chunks=[];let size=0;
  const deadline=setTimeout(()=>req.destroy(),5000);deadline.unref();
  try {
   for await(const chunk of req){size+=chunk.length;if(size>2048){req.destroy();return;}chunks.push(chunk);}
  } finally {clearTimeout(deadline);}
  const form=new URLSearchParams(Buffer.concat(chunks).toString('utf8'));
  const names=[...form.keys()];
  if(new Set(names).size!==names.length||names.some(x=>!['challenge','password','proof'].includes(x)))return deny();
  const attempt=pending.get(uid);
  if(!attempt||attempt.until<Date.now()||attempt.challenge!==form.get('challenge'))return deny();
  pending.delete(uid);
  if(prompt.name==='login'){
   if(!form.has('password'))return deny();
   const digest=createHash('sha256').update(form.get('password')||'').digest();
   if(!timingSafeEqual(digest,passwordDigest))return deny();
   const proof=form.get('proof');
   const amr=['pwd'];
   if(proof!==null){
    const signature=Buffer.from(proof,'base64');
    if(signature.length!==64||signature.toString('base64')!==proof||!verify(null,Buffer.from('DDA_LAB_LOGIN_V1:'+attempt.challenge),second,signature))return deny();
    amr.push('mfa','swk');
   }
   return await provider.interactionFinished(req,res,{login:{accountId:'synthetic-subject',amr}},{mergeWithLastSubmission:false});
  }
  if(prompt.name!=='consent'||session.accountId!=='synthetic-subject')return deny();
  const grant=grantId?await provider.Grant.find(grantId):new provider.Grant({accountId:session.accountId,clientId:params.client_id});
  grant.addOIDCScope('openid');
  return await provider.interactionFinished(req,res,{consent:{grantId:await grant.save()}},{mergeWithLastSubmission:true});
 }catch{if(!res.headersSent)deny();else res.end();}
}).listen(55486,'127.0.0.1',()=>console.log('READY_LOCAL_SYNTHETIC'));
process.on('SIGTERM',()=>server.close(()=>process.exit(0)));

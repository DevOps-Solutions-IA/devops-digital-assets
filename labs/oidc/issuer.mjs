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
const alternate=process.env.DDA_U03B_APPROVER_HASH&&process.env.DDA_U03B_APPROVER_PUBLIC?{
 digest:Buffer.from(process.env.DDA_U03B_APPROVER_HASH,'hex'),
 key:createPublicKey({key:Buffer.from(process.env.DDA_U03B_APPROVER_PUBLIC,'base64'),format:'der',type:'spki'})
}:null;
if(alternate&&(alternate.digest.length!==32||passwordDigest.length!==32||timingSafeEqual(alternate.digest,passwordDigest)||alternate.key.export({format:'der',type:'spki'}).equals(second.export({format:'der',type:'spki'}))))throw new Error('distinct laboratory credentials required');
const reviewerEnabled=!!process.env.DDA_U03C_REVIEWER_HASH||!!process.env.DDA_U03C_REVIEWER_PUBLIC;
if(reviewerEnabled&&(!process.env.DDA_U03C_REVIEWER_HASH||!process.env.DDA_U03C_REVIEWER_PUBLIC))throw new Error('complete reviewer fixture required');
const reviewer=reviewerEnabled?{digest:Buffer.from(process.env.DDA_U03C_REVIEWER_HASH,'hex'),key:createPublicKey({key:Buffer.from(process.env.DDA_U03C_REVIEWER_PUBLIC,'base64'),format:'der',type:'spki'})}:null;
if(reviewer&&(reviewer.digest.length!==32||passwordDigest.length!==32||reviewer.key.asymmetricKeyType!=='ed25519'||timingSafeEqual(reviewer.digest,passwordDigest)||reviewer.key.export({format:'der',type:'spki'}).equals(second.export({format:'der',type:'spki'}))||(alternate&&(timingSafeEqual(reviewer.digest,alternate.digest)||reviewer.key.export({format:'der',type:'spki'}).equals(alternate.key.export({format:'der',type:'spki'}))))))throw new Error('distinct reviewer credentials required');
const recognized=id=>id==='synthetic-subject'||(alternate!==null&&id==='synthetic-approver')||(reviewer!==null&&id==='synthetic-reviewer');

writeFileSync(process.env.DDA_PIN,JSON.stringify({kid:key.kid,n:key.n,e:key.e}),{flag:'wx',mode:0o600});
const provider=new Provider(issuer,{
 clients:[{client_id:'dda-local-client',require_auth_time:true,redirect_uris:['http://127.0.0.1:55487/callback'],response_types:['code'],grant_types:['authorization_code'],token_endpoint_auth_method:'none',id_token_signed_response_alg:'RS256'}],
 jwks:{keys:[key]},pkce:{required:()=>true},ttl:{IdToken:300,AuthorizationCode:60},
 claims:{openid:['sub','amr','auth_time']},
 features:{devInteractions:{enabled:false}},
 cookies:{keys:[randomBytes(32).toString('hex')]},
 interactions:{url:(_ctx,i)=>'/interaction/'+i.uid},

 async findAccount(_ctx,id){if(!recognized(id))return undefined;return {accountId:id,async claims(){return {sub:id}}};}
});

const handler=provider.callback();
const pending=new Map();
const server=createServer({maxHeaderSize:8192,headersTimeout:3000,requestTimeout:6000,keepAliveTimeout:1500,connectionsCheckingInterval:500},async(req,res)=>{
 let language='en';
 const deny=(reason='interaction_denied')=>{
  if(process.env.DDA_WEB_INTERACTION==='1')console.log('DENIED_'+reason);
  if(process.env.DDA_WEB_INTERACTION==='1'&&['password','challenge','proof'].includes(reason)&&(req.headers.accept||'').includes('text/html')){
   const es=language==='es';res.writeHead(403,{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store','Content-Security-Policy':"default-src 'none';frame-ancestors 'none'",'Referrer-Policy':'same-origin'});
   return res.end(`<!doctype html><html lang="${es?'es':'en'}"><meta charset="utf-8"><title>LAB ONLY</title><h1>${es?'Acceso denegado':'Access denied'}</h1><p>${es?'Comprueba tus credenciales y vuelve a intentarlo.':'Check your credentials and try again.'}</p><a href="">${es?'Reintentar':'Retry'}</a></html>`);
  }res.writeHead(403);res.end();
 };
 if(req.headers.host!=='127.0.0.1:55486'||req.url.length>4096) return deny();
 if(!req.url.startsWith('/interaction/')) return handler(req,res);
 try {
  const {uid,prompt,params,session,grantId}=await provider.interactionDetails(req,res);
  if(process.env.DDA_WEB_INTERACTION==='1')console.log('INTERACTION_'+req.method+'_'+prompt.name+'_'+(prompt.reasons||[]).join(','));
  if(req.url!=='/interaction/'+uid || params.client_id!=='dda-local-client') return deny();
  language=params.ui_locales==='es'?'es':'en';
  res.setHeader('Cache-Control','no-store');
  if(req.method==='GET'){
   for(const [id,entry] of pending)if(entry.until<=Date.now())pending.delete(id);
   if(!pending.has(uid)&&pending.size>=64)return deny();
   const challenge=randomBytes(32).toString('hex');
   pending.set(uid,{challenge,until:Date.now()+60000});
   // F02 opt-in HTML interaction for the independent laboratory issuer. F01 JSON contract retained.
   if(process.env.DDA_WEB_INTERACTION==='1'&&(req.headers.accept||'').includes('text/html')){
    const es=params.ui_locales==='es';
    const login=prompt.name==='login';
    if(!login&&prompt.name!=='consent')return deny();
    const title=login?(es?'Iniciar sesión de laboratorio':'Laboratory sign-in'):(es?'Autorizar acceso':'Authorize access');
    res.setHeader('Content-Type','text/html; charset=utf-8');
    res.setHeader('Content-Security-Policy',"default-src 'none';style-src 'unsafe-inline';form-action 'self' http://127.0.0.1:55487/callback http://127.0.0.1:55502;frame-ancestors 'none'");
    res.setHeader('Referrer-Policy','same-origin');
    const credentials=login?`<label>${es?'Contraseña sintética':'Synthetic password'}<input type="password" name="password" required autocomplete="current-password"></label><details><summary>${es?'Prueba de posesión (MFA)':'Possession proof (MFA)'}</summary><p>${es?'Desafío de laboratorio':'Laboratory challenge'}: <code>${challenge}</code></p><label>${es?'Firma del desafío':'Challenge signature'}<input name="proof" autocomplete="off"></label></details>`:'';
    return res.end(`<!doctype html><html lang="${es?'es':'en'}"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title><style>body{background:#edeef5;color:#1a1a1a;font:16px system-ui;margin:0;display:grid;place-items:center;min-height:100vh}main{background:white;padding:2rem;border-radius:12px;width:min(90%,420px);box-sizing:border-box}label{display:grid;gap:6px;margin:16px 0}input,button{box-sizing:border-box;width:100%;padding:12px;font:inherit;border:1px solid #757b81;border-radius:8px}button{background:#9fff00;color:#1a1a1a;font-weight:700;cursor:pointer}code{overflow-wrap:anywhere}p{color:#515a67}summary{cursor:pointer}</style><main><h1>${title}</h1><p>DevOps Digital Assets · LAB ONLY</p><form method="post"><input type="hidden" name="challenge" value="${challenge}">${credentials}<button type="submit">${es?'Continuar':'Continue'}</button></form></main></html>`);
   }
   res.setHeader('Content-Type','application/json');
   return res.end(JSON.stringify({challenge,prompt:prompt.name}));
  }
  if(req.method!=='POST'||req.headers.origin!==issuer||req.headers['content-type']!=='application/x-www-form-urlencoded')return deny('form_origin_or_content');
  const chunks=[];let size=0;
  const deadline=setTimeout(()=>req.destroy(),5000);deadline.unref();
  try {
   for await(const chunk of req){size+=chunk.length;if(size>2048){req.destroy();return;}chunks.push(chunk);}
  } finally {clearTimeout(deadline);}
  const form=new URLSearchParams(Buffer.concat(chunks).toString('utf8'));
  const names=[...form.keys()];
  if(new Set(names).size!==names.length||names.some(x=>!['challenge','password','proof'].includes(x)))return deny();
  const attempt=pending.get(uid);
  if(!attempt||attempt.until<Date.now()||attempt.challenge!==form.get('challenge'))return deny('challenge');
  pending.delete(uid);
  if(prompt.name==='login'){
   if(!form.has('password'))return deny();
   const digest=createHash('sha256').update(form.get('password')||'').digest();
   const primary=timingSafeEqual(digest,passwordDigest);
   const approval=alternate&&timingSafeEqual(digest,alternate.digest);
   const review=reviewer&&timingSafeEqual(digest,reviewer.digest);
   if(!primary&&!approval&&!review)return deny('password');
   const accountId=primary?'synthetic-subject':approval?'synthetic-approver':'synthetic-reviewer';
   const possessionKey=primary?second:approval?alternate.key:reviewer.key;
   const proof=form.get('proof');
   const amr=['pwd'];
   if(proof!==null&&!(process.env.DDA_WEB_INTERACTION==='1'&&proof==='')){
    const signature=Buffer.from(proof,'base64');
    if(signature.length!==64||signature.toString('base64')!==proof||!verify(null,Buffer.from('DDA_LAB_LOGIN_V1:'+attempt.challenge),possessionKey,signature))return deny('proof');
    amr.push('mfa','swk');
   }
   return await provider.interactionFinished(req,res,{login:{accountId,amr}},{mergeWithLastSubmission:false});
  }
  if(prompt.name!=='consent'||!recognized(session.accountId))return deny();
  const grant=grantId?await provider.Grant.find(grantId):new provider.Grant({accountId:session.accountId,clientId:params.client_id});
  if(process.env.DDA_WEB_INTERACTION==='1'){
   const details=prompt.details||{};
   if((details.missingOIDCScope||[]).some(x=>x!=='openid')||(details.missingOIDCClaims||[]).some(x=>!['sub','amr','auth_time'].includes(x))||details.missingResourceScopes||details.rar)return deny('scope');
   if(details.missingOIDCClaims)grant.addOIDCClaims(details.missingOIDCClaims);
  }
  grant.addOIDCScope('openid');
  return await provider.interactionFinished(req,res,{consent:{grantId:await grant.save()}},{mergeWithLastSubmission:true});
 }catch{if(!res.headersSent)deny('interaction_error');else res.end();}
}).listen(55486,'127.0.0.1',()=>console.log('READY_LOCAL_SYNTHETIC'));
process.on('SIGTERM',()=>server.close(()=>process.exit(0)));

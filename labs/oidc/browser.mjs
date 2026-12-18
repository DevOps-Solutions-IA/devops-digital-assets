// Disposable Chromium profile, private debugging pipe, loopback redirect only.
import {spawn} from 'node:child_process';
import {createServer} from 'node:http';
import {mkdtempSync} from 'node:fs';
import {createPrivateKey,sign} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';
const base='http://127.0.0.1:55486',callback='http://127.0.0.1:55487/callback';
const params=JSON.parse(await new Promise(resolve=>{
 let s='';process.stdin.on('data',b=>s+=b).on('end',()=>resolve(s));
}));
let code;
const listener=createServer((req,res)=>{
 const u=new URL(req.url,callback);
 if(u.origin!==new URL(callback).origin||u.pathname!=='/callback'||u.searchParams.get('state')!==params.state||code){
  res.writeHead(403);res.end();return;
 }
 code=u.searchParams.get('code');res.setHeader('Cache-Control','no-store');res.end('LAB');
});
await new Promise(resolve=>listener.listen(55487,'127.0.0.1',resolve));
const profile=mkdtempSync(process.cwd()+'/target/browser-');
const chrome=spawn('chromium',['--headless','--disable-gpu','--no-first-run','--disable-background-networking','--disable-sync','--no-proxy-server','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','ignore','pipe','pipe'],env:{PATH:process.env.PATH,HOME:profile}});
let id=0,buffer='',sessionId;
const jobs=new Map();
chrome.stdio[4].setEncoding('utf8').on('data',chunk=>{
 const parts=(buffer+chunk).split('\0');buffer=parts.pop();
 for(const part of parts){
  const x=JSON.parse(part),job=jobs.get(x.id);
  if(job){jobs.delete(x.id);if(x.error)job.reject(Error('browser protocol'));else job.resolve(x.result);}
 }
});
function send(method,params={}){
 return new Promise((resolve,reject)=>{
  jobs.set(++id,{resolve,reject});
  chrome.stdio[3].write(JSON.stringify({id,method,params,sessionId})+'\0');
 });
}
const timeout=setTimeout(()=>{chrome.kill();process.exit(2)},15000);
try{
 const tab=await send('Target.createTarget',{url:'about:blank'});
 sessionId=(await send('Target.attachToTarget',{targetId:tab.targetId,flatten:true})).sessionId;
 await send('Page.navigate',{url:base+'/auth?'+new URLSearchParams(params)});
 const seen=new Set();
 for(let n=0;n<120&&!code;n++){
  await delay(80);
  const page=(await send('Runtime.evaluate',{expression:'[location.href,document.body?.innerText]',returnByValue:true})).result.value;
  if(!page||!page[0].startsWith(base+'/interaction/')||seen.has(page[0])||!page[1])continue;
  const info=JSON.parse(page[1]);
  if(!/^[0-9a-f]{64}$/.test(info.challenge))throw Error('challenge');
  seen.add(page[0]);
  const form={challenge:info.challenge};
  if(info.prompt==='login'){
   form.password=process.env.DDA_PASSWORD;
   const key=createPrivateKey({format:'der',type:'pkcs8',key:Buffer.from('302e020100300506032b657004220420'+process.env.DDA_SECOND,'hex')});
   form.proof=sign(null,Buffer.from('DDA_LAB_LOGIN_V1:'+info.challenge),key).toString('base64');
  }else if(info.prompt!=='consent')throw Error('unexpected prompt');
  const expression='('+function submit(url,fields){
   if(location.href!==url)return;
   const f=document.createElement('form');f.method='post';f.action=url;
   for(const [name,value] of Object.entries(fields)){
    const i=document.createElement('input');i.type='hidden';i.name=name;i.value=value;f.append(i);
   }
   document.body.append(f);f.submit();
  }.toString()+')('+JSON.stringify(page[0])+','+JSON.stringify(form)+')';
  await send('Runtime.evaluate',{expression});
 }
 if(!code||seen.size<2)throw Error('authorization incomplete');
 process.stdout.write(code);
}finally{clearTimeout(timeout);listener.close();chrome.kill();}

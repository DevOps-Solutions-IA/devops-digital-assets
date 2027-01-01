import {IdentityError} from './identity'
export const nativeStatuses=['PENDING_PROOF','PENDING_REVIEW','ADMITTED_NATIVE','REJECTED','REVOKED'] as const
export type NativeStatus=typeof nativeStatuses[number]
export const nativeNetworks=['eip155:1','eip155:137','eip155:56','eip155:42161','eip155:10','eip155:8453','eip155:43114','eip155:11155111','tron:0x2b6653dc','tron:0x94a9059e','tron:0xcd8690dc','solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp','solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1','solana:4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z','bip122:000000000019d6689c085ae165831e93','bip122:000000000933ea01ad0ee984209779ba','bip122:00000008819873e925422c1ff0f99f7c'] as const
export type NativeNetwork=typeof nativeNetworks[number]
export type NativeWallet={wallet_ref:string;chain_id:NativeNetwork;address:string;case_ref:string;status:NativeStatus;can_prove:boolean;can_renew:boolean;can_reattest:boolean;can_review:boolean;can_revoke:boolean}
export type NativePage={items:NativeWallet[];next_after:string|null}
export type NativeInput={wallet_ref:string;chain_id:NativeNetwork;address:string;case_ref:string}
export type NativeChallenge={nonce:string;expires_at:number;message:string;purpose:'PROOF'|'RENEWAL'|'REATTEST'}
export type NativeAuditItem={source_kind:'U03C_LAB_ED25519'|'NATIVE_CONTROL';wallet_ref:string;finding:'NOT_NATIVE_CHAIN_PROOF'|'NATIVE_PROOF_RECORDED'|'REATTESTATION_REQUIRED'}
export type NativeAudit={items:NativeAuditItem[];reattestation:string}
function fail():never{throw new IdentityError(503)}
function exact(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)fail();return v as Record<string,unknown>}
export function nativeRef(v:unknown):v is string{return typeof v==='string'&&/^[A-Za-z0-9_-]{1,128}$/.test(v)}
function ref(v:unknown):string{if(!nativeRef(v))fail();return v}
function status(v:unknown):NativeStatus{if(!nativeStatuses.includes(v as NativeStatus))fail();return v as NativeStatus}
function network(v:unknown):NativeNetwork{if(!nativeNetworks.includes(v as NativeNetwork))fail();return v as NativeNetwork}
function address(v:unknown):string{if(typeof v!=='string'||v.length<26||v.length>64)fail();return v}
function flag(v:unknown):boolean{if(typeof v!=='boolean')fail();return v}
function lab(x:Record<string,unknown>){if(x.mode!=='LAB_ONLY'||x.real_funds!==false)fail()}
export function parseNativePage(v:unknown):NativePage{
 const x=exact(v,'items,mode,next_after,real_funds');lab(x);if(!Array.isArray(x.items)||x.items.length>20)fail()
 const items:NativeWallet[]=x.items.map((v:unknown)=>{
  const w=exact(v,'address,can_prove,can_reattest,can_renew,can_review,can_revoke,case_ref,chain_id,status,wallet_ref')
  const s=status(w.status)
  if(flag(w.can_prove)&&s!=='PENDING_PROOF')fail()
  if((flag(w.can_renew)||flag(w.can_reattest))&&!['PENDING_REVIEW','ADMITTED_NATIVE'].includes(s))fail()
  if(flag(w.can_review)&&s!=='PENDING_REVIEW')fail()
  if(flag(w.can_revoke)&&['REVOKED','REJECTED'].includes(s))fail()
  return {wallet_ref:ref(w.wallet_ref),chain_id:network(w.chain_id),address:address(w.address),case_ref:ref(w.case_ref),status:s,can_prove:w.can_prove as boolean,can_renew:w.can_renew as boolean,can_reattest:w.can_reattest as boolean,can_review:w.can_review as boolean,can_revoke:w.can_revoke as boolean}
 })
 const next_after=x.next_after===null?null:ref(x.next_after)
 if((next_after!==null&&items.at(-1)?.wallet_ref!==next_after)||items.some((w,i)=>i>0&&items[i-1]!.wallet_ref>=w.wallet_ref))fail()
 return {items,next_after}
}
export function parseNativeChallenge(v:unknown):NativeChallenge{
 const x=exact(v,'expires_at,message,mode,nonce,purpose,real_funds');lab(x)
 const nonce=ref(x.nonce)
 if(nonce.length!==43||typeof x.message!=='string'||!x.message.startsWith('DevOps Digital Assets - native wallet control v1\n')||x.message.length>1024||typeof x.expires_at!=='number'||!Number.isSafeInteger(x.expires_at)||x.expires_at<=0||!['PROOF','RENEWAL','REATTEST'].includes(String(x.purpose)))fail()
 return {nonce,message:x.message,expires_at:x.expires_at,purpose:x.purpose as NativeChallenge['purpose']}
}
export function parseNativeAudit(v:unknown):NativeAudit{
 const x=exact(v,'items,mode,real_funds,reattestation');lab(x)
 if(!Array.isArray(x.items)||typeof x.reattestation!=='string'||!x.reattestation)fail()
 const items:NativeAuditItem[]=x.items.map((v:unknown)=>{
  const i=exact(v,'finding,source_kind,wallet_ref')
  if(!['U03C_LAB_ED25519','NATIVE_CONTROL'].includes(String(i.source_kind))||!['NOT_NATIVE_CHAIN_PROOF','NATIVE_PROOF_RECORDED','REATTESTATION_REQUIRED'].includes(String(i.finding)))fail()
  return {source_kind:i.source_kind as NativeAuditItem['source_kind'],wallet_ref:ref(i.wallet_ref),finding:i.finding as NativeAuditItem['finding']}
 })
 return {items,reattestation:x.reattestation}
}
export function normalizeNativeSignature(v:string){const hex=v.startsWith('0x')||v.startsWith('0X')?v.slice(2):v;if(/^[0-9a-fA-F]{128}$|^[0-9a-fA-F]{130}$/.test(hex))return hex.toLowerCase();if(/^[A-Za-z0-9+/=]{8,4096}$/.test(v))return Array.from(new TextEncoder().encode(v),b=>b.toString(16).padStart(2,'0')).join('');return ''}
export function validNative(v:NativeInput){return nativeRef(v.wallet_ref)&&nativeRef(v.case_ref)&&nativeNetworks.includes(v.chain_id)&&v.address.length>=26&&v.address.length<=64}
async function request(review:boolean,path:string,signal:AbortSignal,data?:Record<string,string>):Promise<unknown>{
 const r=await fetch('/portal-api/'+(review?'admin':'client')+'/native-wallets'+path,{credentials:'same-origin',cache:'no-store',signal,...(data===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)})})
 if(!r.ok)throw new IdentityError(r.status)
 return await r.json()
}
function result(v:unknown,wallet:string,allowed:NativeStatus[]){const x=exact(v,'mode,real_funds,status,wallet_ref');lab(x);const s=status(x.status);if(x.wallet_ref!==wallet||!allowed.includes(s))fail();return s}
export async function nativePage(review:boolean,after:string,signal:AbortSignal){return parseNativePage(await request(review,'?after='+encodeURIComponent(after)+'&limit=10',signal))}
export async function nativeSubmit(v:NativeInput,signal:AbortSignal){if(!validNative(v))fail();const x=exact(await request(false,'',signal,v),'address,chain_id,mode,real_funds,status,wallet_ref');lab(x);if(x.wallet_ref!==v.wallet_ref||x.chain_id!==v.chain_id||typeof x.address!=='string')fail();return status(x.status)}
export async function nativeChallenge(w:string,purpose:'PROOF'|'RENEWAL'|'REATTEST',signal:AbortSignal){return parseNativeChallenge(await request(false,'/'+encodeURIComponent(w)+'/'+(purpose==='PROOF'?'challenge':purpose==='RENEWAL'?'renew':'reattest'),signal,{}))}
export async function nativeProof(w:string,ch:NativeChallenge,signature:string,signal:AbortSignal){const hex=normalizeNativeSignature(signature);if(!hex)fail();const x=exact(await request(false,'/'+encodeURIComponent(w)+'/proof',signal,{nonce:ch.nonce,signature:hex}),'mode,purpose,real_funds,status,wallet_ref');lab(x);if(x.wallet_ref!==w||x.purpose!==ch.purpose)fail();return status(x.status)}
export async function nativeDecision(w:string,decision:'APPROVE'|'REJECT',signal:AbortSignal){return result(await request(true,'/'+encodeURIComponent(w)+'/decision',signal,{decision}),w,[decision==='APPROVE'?'ADMITTED_NATIVE':'REJECTED'])}
export async function nativeRevoke(w:string,signal:AbortSignal){return result(await request(true,'/'+encodeURIComponent(w)+'/revoke',signal,{}),w,['REVOKED'])}
export async function nativeAuditRead(signal:AbortSignal){
 const r=await fetch('/portal-api/admin/native-wallets/historical-audit',{credentials:'same-origin',cache:'no-store',signal})
 if(!r.ok)throw new IdentityError(r.status)
 return parseNativeAudit(await r.json())
}
export async function nativeAudit(signal:AbortSignal){
 const r=await fetch('/portal-api/admin/native-wallets/historical-audit',{credentials:'same-origin',cache:'no-store',signal,method:'POST',headers:{'Content-Type':'application/json'},body:'{}'})
 if(!r.ok)throw new IdentityError(r.status)
 return parseNativeAudit(await r.json())
}

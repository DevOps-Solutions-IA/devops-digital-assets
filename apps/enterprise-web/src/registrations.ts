import {IdentityError} from './identity'
import type {WalletAsset,Challenge} from './wallets'
export const registrationStatuses=['PENDING_PROOF','PENDING_REVIEW','ADMITTED_LAB','REJECTED'] as const
export type RegistrationStatus=typeof registrationStatuses[number]
export const registrationAssets=['USDT_TRON','USDT_ETHEREUM','USDC_ETHEREUM'] as const
export type Registration={wallet_ref:string;asset:WalletAsset;case_ref:string;fingerprint:string;status:RegistrationStatus;can_prove:boolean;can_review:boolean}
export type RegistrationPage={items:Registration[];next_after:string|null}
export type RegistrationInput={wallet_ref:string;asset:WalletAsset;case_ref:string;public_key:string}
function fail():never{throw new IdentityError(503)}
function exact(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)fail();return v as Record<string,unknown>}
export function registrationRef(v:unknown):v is string{return typeof v==='string'&&/^[A-Za-z0-9_-]{1,128}$/.test(v)}
function ref(v:unknown):string{if(!registrationRef(v))fail();return v}
function status(v:unknown):RegistrationStatus{if(!registrationStatuses.includes(v as RegistrationStatus))fail();return v as RegistrationStatus}
export function parseRegistrationPage(v:unknown):RegistrationPage{
 const x=exact(v,'items,mode,next_after');if(x.mode!=='LAB_ONLY'||!Array.isArray(x.items)||x.items.length>20)fail()
 const items:Registration[]=x.items.map((v:unknown)=>{const w=exact(v,'asset,can_prove,can_review,case_ref,fingerprint,status,wallet_ref');const s=status(w.status);if(!registrationAssets.includes(w.asset as WalletAsset)||typeof w.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(w.fingerprint)||typeof w.can_prove!=='boolean'||typeof w.can_review!=='boolean'||(w.can_prove&&s!=='PENDING_PROOF')||(w.can_review&&!['PENDING_PROOF','PENDING_REVIEW'].includes(s)))fail();return {wallet_ref:ref(w.wallet_ref),asset:w.asset as WalletAsset,case_ref:ref(w.case_ref),fingerprint:w.fingerprint,status:s,can_prove:w.can_prove,can_review:w.can_review}})
 const next_after=x.next_after===null?null:ref(x.next_after)
 if((next_after!==null&&items.at(-1)?.wallet_ref!==next_after)||items.some((w,i)=>i>0&&items[i-1]!.wallet_ref>=w.wallet_ref))fail()
 return {items,next_after}
}
export function parseRegistrationChallenge(v:unknown):Challenge{
 const x=exact(v,'expires_at,message,mode,nonce'),nonce=ref(x.nonce)
 if(x.mode!=='LAB_ONLY'||nonce.length!==43||typeof x.message!=='string'||!x.message.startsWith('DDA_LAB_NEW_WALLET_V1:')||x.message.length>768||typeof x.expires_at!=='number'||!Number.isSafeInteger(x.expires_at)||x.expires_at<=0||x.expires_at>8640000000000)fail()
 return {nonce,message:x.message,expires_at:x.expires_at}
}
function result(v:unknown,wallet:string,allowed:RegistrationStatus[]){const x=exact(v,'mode,status,wallet_ref');const s=status(x.status);if(x.mode!=='LAB_ONLY'||x.wallet_ref!==wallet||!allowed.includes(s))fail();return s}
async function request(review:boolean,path:string,signal:AbortSignal,data?:Record<string,string>):Promise<unknown>{
 const r=await fetch('/portal-api/'+(review?'admin':'client')+'/wallet-registrations'+path,{credentials:'same-origin',cache:'no-store',signal,...(data===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)})});if(!r.ok)throw new IdentityError(r.status);return await r.json()
}
export function validRegistration(v:RegistrationInput){return registrationRef(v.wallet_ref)&&registrationRef(v.case_ref)&&registrationAssets.includes(v.asset)&&/^[a-f0-9]{64}$/.test(v.public_key)&&v.public_key!== '0'.repeat(64)}
export async function registrationPage(review:boolean,after:string,signal:AbortSignal){return parseRegistrationPage(await request(review,'?after='+encodeURIComponent(after)+'&limit=10',signal))}
export async function registrationSubmit(v:RegistrationInput,signal:AbortSignal){if(!validRegistration(v))fail();return result(await request(false,'',signal,v),v.wallet_ref,['PENDING_PROOF','PENDING_REVIEW'])}
export async function registrationChallenge(w:string,signal:AbortSignal){return parseRegistrationChallenge(await request(false,'/'+encodeURIComponent(w)+'/challenge',signal,{}))}
export async function registrationProof(w:string,ch:Challenge,signature:string,signal:AbortSignal){return result(await request(false,'/'+encodeURIComponent(w)+'/proof',signal,{nonce:ch.nonce,signature}),w,['PENDING_REVIEW'])}
export async function registrationDecision(w:string,decision:'APPROVE'|'REJECT',signal:AbortSignal){return result(await request(true,'/'+encodeURIComponent(w)+'/decision',signal,{decision}),w,[decision==='APPROVE'?'ADMITTED_LAB':'REJECTED'])}

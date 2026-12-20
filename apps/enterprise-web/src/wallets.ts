import {IdentityError} from './identity'
import {parseMoney,statuses} from './portal'
import type {Money,OrderStatus} from './portal'
export type WalletAsset='USDT_TRON'|'USDT_ETHEREUM'|'USDC_ETHEREUM'
export type WalletStatus='ALLOWLISTED'|'LAB_KEY_VERIFIED'|'REVOKED'
export type Wallet={wallet_ref:string;asset:WalletAsset;status:WalletStatus}
export type WalletPage={items:Wallet[];next_after:string|null}
export type Challenge={nonce:string;expires_at:number;message:string}
export type Funding={order_id:string;quote_id:string;wallet_ref:string;principal:Money;fee:Money;total:Money;delivery:Money;reference:string|null;expires_at:number;order_status:OrderStatus;wallet_status:'REVOKED'|'UNAVAILABLE'|'ALLOWLISTED';order_proof_active:boolean}
function fail():never{throw new IdentityError(503)}
function exact(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)fail();return v as Record<string,unknown>}
function ref(v:unknown):string{if(typeof v!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(v))fail();return v}
function date(v:unknown):number{if(typeof v!=='number'||!Number.isSafeInteger(v)||v<=0||v>8640000000000)fail();return v}
function asset(v:unknown):WalletAsset{if(v!=='USDT_TRON'&&v!=='USDC_ETHEREUM'&&v!=='USDT_ETHEREUM')fail();return v}
export function network(a:WalletAsset){return a==='USDT_TRON'?'TRON':'ETHEREUM'}
export function parseWalletPage(v:unknown):WalletPage{
 const x=exact(v,'items,mode,next_after');if(x.mode!=='LAB_ONLY'||!Array.isArray(x.items)||x.items.length>20)fail()
 const items:Wallet[]=x.items.map((v:unknown)=>{const w=exact(v,'asset,status,wallet_ref');if(w.status!=='ALLOWLISTED'&&w.status!=='LAB_KEY_VERIFIED'&&w.status!=='REVOKED')fail();return {wallet_ref:ref(w.wallet_ref),asset:asset(w.asset),status:w.status}})
 const next_after=x.next_after===null?null:ref(x.next_after)
 if((next_after!==null&&items.at(-1)?.wallet_ref!==next_after)||items.some((w,i)=>i>0&&items[i-1]!.wallet_ref>=w.wallet_ref))fail()
 return {items,next_after}
}
export function parseChallenge(v:unknown):Challenge{
 const x=exact(v,'expires_at,message,mode,nonce');const nonce=ref(x.nonce)
 if(x.mode!=='LAB_ONLY'||nonce.length!==43||typeof x.message!=='string'||!x.message.startsWith('DDA_LAB_KEY_CONTROL_V1:')||x.message.length>512)fail()
 return {nonce,expires_at:date(x.expires_at),message:x.message}
}
export function parseFunding(v:unknown):Funding{
 const x=exact(v,'delivery_asset,delivery_units,expires_at,fee_units,mode,order_id,order_proof_active,order_status,principal_asset,principal_units,quote_id,reference,total_units,transfer_allowed,wallet_ref,wallet_status')
 if(x.mode!=='LAB_ONLY'||x.transfer_allowed!==false||typeof x.order_proof_active!=='boolean'||!statuses.includes(x.order_status as OrderStatus)||!['REVOKED','UNAVAILABLE','ALLOWLISTED'].includes(String(x.wallet_status)))fail()
 if(x.principal_asset!=='USD'&&x.principal_asset!=='COP')fail()
 const fiat=(units:unknown)=>parseMoney({asset:x.principal_asset,minor_units:units,scale:2,network:'FIAT'})
 const a=asset(x.delivery_asset),order_id=ref(x.order_id)
 if(!/^[1-9][0-9]{0,18}$/.test(order_id)||BigInt(order_id)>9223372036854775807n)fail()
 return {order_id,quote_id:ref(x.quote_id),wallet_ref:ref(x.wallet_ref),principal:fiat(x.principal_units),fee:fiat(x.fee_units),total:fiat(x.total_units),delivery:parseMoney({asset:a,minor_units:x.delivery_units,scale:6,network:network(a)}),reference:x.reference===null?null:ref(x.reference),expires_at:date(x.expires_at),order_status:x.order_status as OrderStatus,wallet_status:x.wallet_status as Funding['wallet_status'],order_proof_active:x.order_proof_active}
}
async function request(path:string,signal:AbortSignal,data?:Record<string,string>):Promise<unknown>{
 const r=await fetch('/portal-api/client/'+path,{credentials:'same-origin',cache:'no-store',signal,...(data===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)})})
 if(!r.ok)throw new IdentityError(r.status)
 return await r.json()
}
export async function walletPage(after:string,signal:AbortSignal){return parseWalletPage(await request('wallets?after='+encodeURIComponent(after)+'&limit=10',signal))}
export async function walletChallenge(wallet:string,signal:AbortSignal){return parseChallenge(await request('wallets/'+encodeURIComponent(wallet)+'/challenge',signal,{}))}
export async function walletProof(wallet:string,ch:Challenge,signature:string,signal:AbortSignal){
 const v=exact(await request('wallets/'+encodeURIComponent(wallet)+'/proof',signal,{nonce:ch.nonce,signature}),'mode,status')
 if(v.mode!=='LAB_ONLY'||v.status!=='LAB_KEY_VERIFIED')fail()
}
export async function walletRevoke(wallet:string,signal:AbortSignal){
 const v=exact(await request('wallets/'+encodeURIComponent(wallet)+'/revoke',signal,{}),'mode,status')
 if(v.mode!=='LAB_ONLY'||v.status!=='REVOKED')fail()
}
export async function fundingInstruction(order:string,signal:AbortSignal){const f=parseFunding(await request('orders/'+encodeURIComponent(order)+'/funding',signal));if(f.order_id!==order)fail();return f}

export type OrderChallenge={order_id:string;nonce:string;expires_at:number;signing_bytes:string}
export function parseOrderChallenge(v:unknown):OrderChallenge{
 const x=exact(v,'expires_at,mode,nonce,order_id,signing_bytes,transfer_allowed'),order_id=ref(x.order_id),nonce=ref(x.nonce)
 if(x.mode!=='LAB_ONLY'||x.transfer_allowed!==false||nonce.length!==43||!(/^[1-9][0-9]{0,18}$/).test(order_id)||BigInt(order_id)>9223372036854775807n||typeof x.signing_bytes!=='string'||!/^[A-Za-z0-9_-]{1,2048}$/.test(x.signing_bytes))fail()
 return {order_id,nonce,expires_at:date(x.expires_at),signing_bytes:x.signing_bytes}
}
export async function orderWalletChallenge(order:string,signal:AbortSignal){
 const c=parseOrderChallenge(await request('orders/'+encodeURIComponent(order)+'/wallet/challenge',signal,{}))
 if(c.order_id!==order)fail()
 return c
}
export async function orderWalletProof(order:string,challenge:OrderChallenge,signature:string,signal:AbortSignal){
 if(challenge.order_id!==order)fail()
 const v=exact(await request('orders/'+encodeURIComponent(order)+'/wallet/proof',signal,{nonce:challenge.nonce,signature}),'mode,status,transfer_allowed')
 if(v.mode!=='LAB_ONLY'||v.status!=='LAB_ORDER_AUTHORIZED'||v.transfer_allowed!==false)fail()
}

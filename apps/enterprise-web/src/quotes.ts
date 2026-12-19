import {IdentityError} from './identity'
import {parseMoney} from './portal'
import type {Money} from './portal'
export type Fiat='USD'|'COP'
export type Target='USDC_ETHEREUM'|'USDT_ETHEREUM'|'USDT_TRON'
export type QuoteStatus='OFFERED'|'ACCEPTED'|'APPROVED'|'EXPIRED'
export type Quote={quote_id:string;principal:Money;delivery:Money;fee:Money;total:Money;terms_hash:string;expires_at:number;wallet_ref:string;fee_bps:number}
export type QuoteItem={quote_id:string;status:QuoteStatus;expires_at:number}
export type QuotePage={items:QuoteItem[];next_before:string|null}
export type Options={cases:{case_ref:string;asset:Fiat}[];wallets:{wallet_ref:string;asset:Target}[]}
export type QuoteInput={principal:{asset:Fiat;minor_units:string};target_asset:Target;case_ref:string;wallet_ref:string}
const stati=['OFFERED','ACCEPTED','APPROVED','EXPIRED']
const fiat=['USD','COP'],targets=['USDC_ETHEREUM','USDT_ETHEREUM','USDT_TRON']
function fail():never{throw new IdentityError(503)}
function exact(v:unknown,k:string):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==k)fail()
 return v as Record<string,unknown>
}
export function validRef(v:unknown):v is string{return typeof v==='string'&&/^[A-Za-z0-9_-]{1,128}$/.test(v)}
function time(v:unknown):number{if(typeof v!=='number'||!Number.isSafeInteger(v)||v<=0||v>8640000000000)fail();return v}
export function parseQuote(v:unknown):Quote{
 const x=exact(v,'delivery,expires_at,fee,fee_bps,principal,quote_id,terms_hash,total,wallet_ref')
 if(!validRef(x.quote_id)||!validRef(x.wallet_ref)||typeof x.terms_hash!=='string'||!/^[0-9a-f]{64}$/.test(x.terms_hash)||typeof x.fee_bps!=='number'||!Number.isInteger(x.fee_bps)||x.fee_bps<0||x.fee_bps>10000)fail()
 const principal=parseMoney(x.principal),delivery=parseMoney(x.delivery),fee=parseMoney(x.fee),total=parseMoney(x.total)
 if(!fiat.includes(principal.asset)||!targets.includes(delivery.asset)||fee.asset!==principal.asset||total.asset!==principal.asset)fail()
 return {quote_id:x.quote_id,wallet_ref:x.wallet_ref,terms_hash:x.terms_hash,expires_at:time(x.expires_at),fee_bps:x.fee_bps,principal,delivery,fee,total}
}
export function parseQuotePage(v:unknown):QuotePage{
 const x=exact(v,'items,next_before')
 if(!Array.isArray(x.items)||x.items.length>20)fail()
 const items:QuoteItem[]=x.items.map((v:unknown)=>{
  const r=exact(v,'expires_at,quote_id,status')
  if(!validRef(r.quote_id)||!stati.includes(r.status as string))fail()
  return {quote_id:r.quote_id,status:r.status as QuoteStatus,expires_at:time(r.expires_at)}
 })
 for(let i=1;i<items.length;i++)if(items[i-1]!.quote_id<=items[i]!.quote_id)fail()
 const next=x.next_before
 if(next!==null&&(!validRef(next)||next!==items.at(-1)?.quote_id))fail()
 return {items,next_before:next}
}
export function parseOptions(v:unknown):Options{
 const x=exact(v,'cases,wallets')
 if(!Array.isArray(x.cases)||!Array.isArray(x.wallets)||x.cases.length>50||x.wallets.length>50)fail()
 return {cases:x.cases.map((v:unknown)=>{const c=exact(v,'asset,case_ref');if(!validRef(c.case_ref)||!fiat.includes(c.asset as string))fail();return {case_ref:c.case_ref,asset:c.asset as Fiat}}),wallets:x.wallets.map((v:unknown)=>{const w=exact(v,'asset,wallet_ref');if(!validRef(w.wallet_ref)||!targets.includes(w.asset as string))fail();return {wallet_ref:w.wallet_ref,asset:w.asset as Target}})}
}
// Exact text-to-minor-unit input normalization only. No FX, fee or rounding.
export function normalizeFiat(v:string):string|null{
 if(!/^(0|[1-9][0-9]{0,17})([.,][0-9]{1,2})?$/.test(v))return null
 const [whole,frac='']=v.split(/[.,]/)
 const raw=(whole+frac.padEnd(2,'0')).replace(/^0+(?=\d)/,'')
 if(raw==='0'||BigInt(raw)>18446744073709551615n)return null
 return raw
}
async function api(path:string,signal:AbortSignal,data?:unknown,key?:string):Promise<unknown>{
 const headers:Record<string,string>={}
 if(data!==undefined)headers['Content-Type']='application/json'
 if(key)headers['Idempotency-Key']=key
 const r=await fetch('/portal-api/client/'+path,{method:data===undefined?'GET':'POST',headers,body:data===undefined?undefined:JSON.stringify(data),signal,credentials:'same-origin',cache:'no-store'})
 if(!r.ok)throw new IdentityError(r.status)
 return await r.json()
}
export async function getQuotes(before:string,s:AbortSignal){return parseQuotePage(await api('quotes?before='+encodeURIComponent(before)+'&limit=5',s))}
export async function getOptions(s:AbortSignal){return parseOptions(await api('quote-options',s))}
export async function getQuote(ref:string,s:AbortSignal){if(!validRef(ref))throw new IdentityError(400);return parseQuote(await api('quotes/'+encodeURIComponent(ref),s))}
export async function requestQuote(input:QuoteInput,key:string,s:AbortSignal){return parseQuote(await api('quotes',s,input,key))}
export async function acceptQuote(q:Quote,s:AbortSignal){
 const v=exact(await api('quotes/'+encodeURIComponent(q.quote_id)+'/accept',s,{terms_hash:q.terms_hash}),'accepted,new')
 if(v.accepted!==true||typeof v.new!=='boolean')fail()
}
export async function approveQuote(q:Quote,s:AbortSignal){
 const v=exact(await api('quotes/'+encodeURIComponent(q.quote_id)+'/approve',s,{terms_hash:q.terms_hash},'portal-approve-'+q.quote_id),'order_id')
 if(typeof v.order_id!=='string'||!/^[1-9][0-9]{0,18}$/.test(v.order_id)||BigInt(v.order_id)>9223372036854775807n)fail()
 return v.order_id
}

import {IdentityError} from './identity'
import type {Locale} from './i18n'
const assets={USD:{scale:2,network:'FIAT'},COP:{scale:2,network:'FIAT'},USDC_ETHEREUM:{scale:6,network:'ETHEREUM'},USDT_ETHEREUM:{scale:6,network:'ETHEREUM'},USDT_TRON:{scale:6,network:'TRON'}} as const
type Asset=keyof typeof assets
export type Money={asset:Asset;scale:2|6;network:'FIAT'|'ETHEREUM'|'TRON';minor_units:string}
export const statuses=['RETURNED_LAB','REVIEW_REQUIRED','COMPENSATED_LAB','CANCELLED','RECONCILED_LAB','SIMULATION_PENDING','AWAITING_WALLET_AND_FUNDING'] as const
export type OrderStatus=typeof statuses[number]
export type Order={order_id:string;quote_id:string;approved_at:number;status:OrderStatus;principal:Money;delivery:Money;fee:Money;total:Money}
export type Overview={approved_order_count:string;can_read_orders:boolean;mode:'LAB_ONLY';real_funds:false}
export type OrderPage={items:Order[];next_before:string|null}
function fail():never{throw new IdentityError(503)}
function exact(v:unknown,keys:string):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)fail()
 return v as Record<string,unknown>
}
function uint(v:unknown,max=18446744073709551615n):string{
 if(typeof v!=='string'||!/^(0|[1-9][0-9]{0,19})$/.test(v)||BigInt(v)>max)fail()
 return v
}
function id(v:unknown):string{const s=uint(v,9223372036854775807n);if(s==='0')fail();return s}
export function parseMoney(v:unknown):Money{
 const o=exact(v,'asset,minor_units,network,scale')
 if(typeof o.asset!=='string'||!Object.hasOwn(assets,o.asset))fail()
 const asset=o.asset as Asset,meta=assets[asset]
 if(o.scale!==meta.scale||o.network!==meta.network)fail()
 return {asset,scale:meta.scale,network:meta.network,minor_units:uint(o.minor_units)}
}
export function parseOverview(v:unknown):Overview{
 const o=exact(v,'approved_order_count,can_read_orders,mode,real_funds')
 if(typeof o.can_read_orders!=='boolean'||o.mode!=='LAB_ONLY'||o.real_funds!==false)fail()
 return {approved_order_count:uint(o.approved_order_count),can_read_orders:o.can_read_orders,mode:'LAB_ONLY',real_funds:false}
}
export function parseOrderPage(v:unknown):OrderPage{
 const o=exact(v,'items,next_before')
 if(!Array.isArray(o.items)||o.items.length>20)fail()
 const items:Order[]=o.items.map((item:unknown)=>{
  const x=exact(item,'approved_at,delivery,fee,order_id,principal,quote_id,status,total')
  if(typeof x.quote_id!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(x.quote_id)||typeof x.approved_at!=='number'||!Number.isSafeInteger(x.approved_at)||x.approved_at<=0||x.approved_at>8640000000000||!statuses.includes(x.status as OrderStatus))fail()
  const principal=parseMoney(x.principal),fee=parseMoney(x.fee),total=parseMoney(x.total),delivery=parseMoney(x.delivery)
  if(principal.asset!==fee.asset||principal.asset!==total.asset)fail()
  return {order_id:id(x.order_id),quote_id:x.quote_id,approved_at:x.approved_at,status:x.status as OrderStatus,principal,fee,total,delivery}
 })
 for(let i=1;i<items.length;i++){if(BigInt(items[i-1]!.order_id)<=BigInt(items[i]!.order_id))fail()}
 const next=o.next_before===null?null:id(o.next_before)
 if(next!==null&&items.at(-1)?.order_id!==next)fail()
 return {items,next_before:next}
}
async function read(path:string,signal:AbortSignal):Promise<unknown>{
 const r=await fetch('/portal-api/client/'+path,{cache:'no-store',credentials:'same-origin',signal})
 if(!r.ok)throw new IdentityError(r.status)
 return await r.json()
}
export async function overview(signal:AbortSignal){return parseOverview(await read('overview',signal))}
export async function orderPage(before:string,signal:AbortSignal){return parseOrderPage(await read('orders?before='+encodeURIComponent(before)+'&limit=5',signal))}
// Presentation only: decimal split of exact persisted units, never Number conversion or rounding.
export function formatMoney(m:Money,locale:Locale):string{
 const raw=m.minor_units.padStart(m.scale+1,'0')
 const whole=new Intl.NumberFormat(locale,{maximumFractionDigits:0}).format(BigInt(raw.slice(0,-m.scale)))
 const separator=new Intl.NumberFormat(locale).formatToParts(1.1).find(p=>p.type==='decimal')?.value??'.'
 return whole+separator+raw.slice(-m.scale)+' '+m.asset.split('_')[0]
}

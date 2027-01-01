import {IdentityError} from './identity'
import {parseMoney} from './portal'
import type {Money,OrderStatus} from './portal'
import {statuses} from './portal'
const kinds=['INVOICE_LAB','CREDIT_LAB'] as const
export type DocumentKind=typeof kinds[number]
export type LabDocument={order_id:string;kind:DocumentKind;digest:string;legal_invoice:false;status:OrderStatus;principal:Money;fee:Money;iva:Money}
export type LabDocumentDetail=LabDocument&{rounding:'HALF_UP_V1';mode:'LAB_ONLY';real_funds:false;reverses_digest?:string}
export type DocumentPage={items:LabDocument[];next_before:string|null;mode:'LAB_ONLY';real_funds:false}
export type Statement={kind:'BANK'|'PROVIDER';status:'CONFIRMED'|'REVERSED'|'FINAL'|'REORG';amount:Money;original_amount:Money;corrected:boolean}
export type OrderHistory={order_id:string;status:OrderStatus;uncertainty:boolean;compensated:boolean;statements:Statement[];documents:{kind:DocumentKind;digest:string}[];mode:'LAB_ONLY';real_funds:false}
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
function digest(v:unknown):string{if(typeof v!=='string'||!/^[0-9a-f]{64}$/.test(v))fail();return v}
function kind(v:unknown):DocumentKind{if(typeof v!=='string'||!kinds.includes(v as DocumentKind))fail();return v as DocumentKind}
function status(v:unknown):OrderStatus{if(typeof v!=='string'||!statuses.includes(v as OrderStatus))fail();return v as OrderStatus}
function leak(v:unknown){const dumped=JSON.stringify(v);if(/estimated_own_cost|income_tax|"net"|"route"|"journal"|"ica"|"gmf"|source_name|terms_hash/.test(dumped))fail()}
function item(v:unknown,full:boolean):LabDocumentDetail|LabDocument{
 const keys=full?(statusKeys(v)):'digest,fee,iva,kind,legal_invoice,order_id,principal,status'
 const o=exact(v,keys)
 if(o.legal_invoice!==false)fail()
 const row={order_id:id(o.order_id),kind:kind(o.kind),digest:digest(o.digest),legal_invoice:false as const,status:status(o.status),principal:parseMoney(o.principal),fee:parseMoney(o.fee),iva:parseMoney(o.iva)}
 if(row.principal.asset!==row.fee.asset||row.principal.asset!==row.iva.asset)fail()
 if(!full){leak(row);return row}
 if(o.rounding!=='HALF_UP_V1'||o.mode!=='LAB_ONLY'||o.real_funds!==false)fail()
 const detail:LabDocumentDetail={...row,rounding:'HALF_UP_V1',mode:'LAB_ONLY',real_funds:false}
 if(row.kind==='CREDIT_LAB')detail.reverses_digest=digest(o.reverses_digest)
 else if(o.reverses_digest!==undefined)fail()
 leak(detail);return detail
}
function statusKeys(v:unknown):string{
 if(!v||typeof v!=='object'||Array.isArray(v))fail()
 const keys=Object.keys(v as object).sort().join(',')
 if(keys==='digest,fee,iva,kind,legal_invoice,mode,order_id,principal,real_funds,rounding,status')return keys
 if(keys==='digest,fee,iva,kind,legal_invoice,mode,order_id,principal,real_funds,reverses_digest,rounding,status')return keys
 fail()
}
export function parseDocumentPage(v:unknown):DocumentPage{
 const o=exact(v,'items,mode,next_before,real_funds')
 if(o.mode!=='LAB_ONLY'||o.real_funds!==false||!Array.isArray(o.items)||o.items.length>20)fail()
 const items=o.items.map(x=>item(x,false) as LabDocument)
 for(let i=1;i<items.length;i++){
  const a=items[i-1]!,b=items[i]!
  if(BigInt(a.order_id)<BigInt(b.order_id)||(a.order_id===b.order_id&&a.kind<=b.kind))fail()
 }
 const next=o.next_before===null?null:typeof o.next_before==='string'&&/^[1-9][0-9]{0,18}:(INVOICE_LAB|CREDIT_LAB)$/.test(o.next_before)?o.next_before:fail()
 if(next!==null&&items.at(-1)&&next!==items.at(-1)!.order_id+':'+items.at(-1)!.kind)fail()
 leak(o);return {items,next_before:next,mode:'LAB_ONLY',real_funds:false}
}
export function parseDocument(v:unknown):LabDocumentDetail{return item(v,true) as LabDocumentDetail}
export function parseHistory(v:unknown):OrderHistory{
 const o=exact(v,'compensated,documents,mode,order_id,real_funds,statements,status,uncertainty')
 if(typeof o.uncertainty!=='boolean'||typeof o.compensated!=='boolean'||o.mode!=='LAB_ONLY'||o.real_funds!==false||!Array.isArray(o.statements)||!Array.isArray(o.documents)||o.statements.length>8||o.documents.length>2)fail()
 const st=status(o.status)
 if(o.uncertainty!==(st==='REVIEW_REQUIRED'))fail()
 const statements:Statement[]=o.statements.map((line:unknown)=>{
  const x=exact(line,'amount,corrected,kind,original_amount,status')
  if((x.kind!=='BANK'&&x.kind!=='PROVIDER')||typeof x.status!=='string'||typeof x.corrected!=='boolean')fail()
  if(x.kind==='BANK'&&x.status!=='CONFIRMED'&&x.status!=='REVERSED')fail()
  if(x.kind==='PROVIDER'&&x.status!=='FINAL'&&x.status!=='REORG')fail()
  const amount=parseMoney(x.amount),original_amount=parseMoney(x.original_amount)
  if(x.corrected!==(amount.asset!==original_amount.asset||amount.minor_units!==original_amount.minor_units))fail()
  return {kind:x.kind,status:x.status as Statement['status'],amount,original_amount,corrected:x.corrected}
 })
 const documents=o.documents.map((doc:unknown)=>{
  const x=exact(doc,'digest,kind')
  return {kind:kind(x.kind),digest:digest(x.digest)}
 })
 const out={order_id:id(o.order_id),status:st,uncertainty:o.uncertainty,compensated:o.compensated,statements,documents,mode:'LAB_ONLY' as const,real_funds:false as const}
 leak(out);return out
}
async function read(path:string,signal:AbortSignal):Promise<unknown>{
 const r=await fetch('/portal-api/client/'+path,{cache:'no-store',credentials:'same-origin',signal})
 if(!r.ok)throw new IdentityError(r.status)
 return await r.json()
}
export async function documentPage(before:string,signal:AbortSignal){return parseDocumentPage(await read('documents?before='+encodeURIComponent(before)+'&limit=5',signal))}
export async function documentGet(order:string,kind:DocumentKind,signal:AbortSignal){return parseDocument(await read('documents/'+encodeURIComponent(order)+'/'+kind,signal))}
export async function orderHistory(order:string,signal:AbortSignal){return parseHistory(await read('orders/'+encodeURIComponent(order)+'/history',signal))}

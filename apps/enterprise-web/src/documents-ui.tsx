import {useEffect,useState} from 'react'
import {RefreshCw,ArrowLeft,ArrowRight} from 'lucide-react'
import {Button,Status} from './ui'
import type {Locale} from './i18n'
import {IdentityError} from './identity'
import {formatMoney} from './portal'
import {documentGet,documentPage,orderHistory} from './documents'
import type {DocumentPage,LabDocumentDetail,OrderHistory} from './documents'
const es={heading:'Documentos de laboratorio',intro:'Facturas y notas de crédito emitidas solo tras conciliación real. No son facturas legales.',loading:'Consultando documentos en PostgreSQL',unavailable:'No fue posible consultar los documentos. Los datos anteriores se ocultaron.',forbidden:'Los documentos requieren rol aprobador y MFA vigente.',expired:'Tu sesión ha expirado. Vuelve a iniciar sesión.',refresh:'Actualizar documentos',empty:'No hay documentos emitidos.',invoice:'Factura de laboratorio',credit:'Nota de crédito de laboratorio',order:'Orden',digest:'Huella',download:'Ver documento autorizado',principal:'Principal',fee:'Comisión',iva:'IVA sobre comisión',legal:'No es una factura legal',previous:'Anteriores',next:'Siguientes',history:'Historial y conciliación',uncertainty:'Estado incierto del proveedor: no se reintenta a ciegas.',compensated:'Compensación registrada.',statements:'Extractos independientes',BANK:'Banco',PROVIDER:'Proveedor',CONFIRMED:'Confirmado',REVERSED:'Reversado',FINAL:'Final',REORG:'Reorganización',corrected:'Importe efectivo aprobado',original:'Observación original',noStatements:'Sin extractos independientes todavía.',close:'Cerrar documento',COMPENSATED_LAB:'Compensada (laboratorio)',REVIEW_REQUIRED:'Revisión requerida',RECONCILED_LAB:'Conciliada (laboratorio)'}
type Copy=Record<keyof typeof es,string>
const en:Copy={heading:'Laboratory documents',intro:'Invoices and credit notes issued only after real reconciliation. These are not legal invoices.',loading:'Retrieving documents from PostgreSQL',unavailable:'Documents could not be retrieved. Previous data was hidden.',forbidden:'Documents require the approver role and current MFA.',expired:'Your session has expired. Sign in again.',refresh:'Refresh documents',empty:'No issued documents.',invoice:'Laboratory invoice',credit:'Laboratory credit note',order:'Order',digest:'Digest',download:'View authorized document',principal:'Principal',fee:'Commission',iva:'VAT on commission',legal:'Not a legal invoice',previous:'Previous',next:'Next',history:'History and reconciliation',uncertainty:'Provider status is uncertain: there is no blind retry.',compensated:'Compensation recorded.',statements:'Independent statements',BANK:'Bank',PROVIDER:'Provider',CONFIRMED:'Confirmed',REVERSED:'Reversed',FINAL:'Final',REORG:'Reorganization',corrected:'Approved effective amount',original:'Original observation',noStatements:'No independent statements yet.',close:'Close document',COMPENSATED_LAB:'Compensated (laboratory)',REVIEW_REQUIRED:'Review required',RECONCILED_LAB:'Reconciled (laboratory)'}
function problem(e:unknown,t:Copy){return e instanceof IdentityError?(e.status===401?t.expired:e.status===403?t.forbidden:t.unavailable):t.unavailable}
export function DocumentsPanel({locale}:{locale:Locale}){
 const t=locale==='es'?es:en,[stack,setStack]=useState<string[]>(['']),[refresh,setRefresh]=useState(0),[page,setPage]=useState<DocumentPage>(),[error,setError]=useState<number>(),[busy,setBusy]=useState(true),[detail,setDetail]=useState<LabDocumentDetail>()
 const before=stack.at(-1)??''
 useEffect(()=>{
  let active=true;const ctrl=new AbortController(),timer=setTimeout(()=>ctrl.abort(),14000)
  setPage(undefined);setError(undefined);setBusy(true);setDetail(undefined)
  async function load(){try{const p=await documentPage(before,ctrl.signal);if(active)setPage(p)}catch(e){if(active)setError(e instanceof IdentityError?e.status:503)}finally{clearTimeout(timer);if(active)setBusy(false)}}
  void load();return()=>{active=false;clearTimeout(timer);ctrl.abort()}
 },[before,refresh])
 async function open(order:string,kind:LabDocumentDetail['kind']){
  setDetail(undefined)
  try{setDetail(await documentGet(order,kind,AbortSignal.timeout(14000)))}catch(e){setError(e instanceof IdentityError?e.status:503);setPage(undefined)}
 }
 return <section className="portal-dashboard" aria-label={t.heading}>
 <div className="portal-heading"><div><h2>{t.heading}</h2><p>{t.intro}</p></div><Button busy={busy} onClick={()=>{setStack(['']);setRefresh(v=>v+1)}}><RefreshCw size={17} aria-hidden="true"/>{t.refresh}</Button></div>
 {busy?<div role="status"><Status tone="info">{t.loading}</Status></div>:error!==undefined?<div role="alert"><Status tone="danger">{problem(new IdentityError(error),t)}</Status></div>:page&&<>
 {page.items.length===0?<p>{t.empty}</p>:page.items.map(item=><article className="portal-order" key={item.order_id+item.kind} aria-label={t.order+' '+item.order_id+' '+item.kind}>
 <div className="portal-order-head"><div><strong>{item.kind==='INVOICE_LAB'?t.invoice:t.credit}</strong><p>{t.order} #{item.order_id}</p><p>{t.digest}: {item.digest}</p></div><Status tone={item.status==='COMPENSATED_LAB'?'info':item.status==='REVIEW_REQUIRED'?'danger':'success'}>{item.status==='COMPENSATED_LAB'?t.COMPENSATED_LAB:item.status==='REVIEW_REQUIRED'?t.REVIEW_REQUIRED:item.status==='RECONCILED_LAB'?t.RECONCILED_LAB:item.status}</Status></div>
 <dl className="portal-money">{([{label:t.principal,value:item.principal},{label:t.fee,value:item.fee},{label:t.iva,value:item.iva}]).map(x=><div key={x.label}><dt>{x.label}</dt><dd className="figures">{formatMoney(x.value,locale)}</dd></div>)}</dl>
 <p>{t.legal}</p>
 <Button onClick={()=>void open(item.order_id,item.kind)}>{t.download}</Button>
 </article>)}
 {detail&&<article className="portal-order" aria-label={t.download}><p>{detail.kind==='INVOICE_LAB'?t.invoice:t.credit} · {t.digest}: {detail.digest}</p>{detail.reverses_digest&&<p>{t.credit}: {detail.reverses_digest}</p>}<p>{t.legal}</p><Button onClick={()=>setDetail(undefined)}>{t.close}</Button></article>}
 {(stack.length>1||page.next_before)&&<nav className="portal-pagination" aria-label={t.heading}><Button disabled={stack.length<2} onClick={()=>{setPage(undefined);setStack(s=>s.slice(0,-1))}}><ArrowLeft size={16} aria-hidden="true"/>{t.previous}</Button><Button disabled={!page.next_before} onClick={()=>{const next=page.next_before;if(next){setPage(undefined);setStack(s=>[...s,next])}}}>{t.next}<ArrowRight size={16} aria-hidden="true"/></Button></nav>}
 </>}
 </section>
}
export function HistoryPanel({locale,order}:{locale:Locale;order:string}){
 const t=locale==='es'?es:en,[data,setData]=useState<OrderHistory>(),[error,setError]=useState<number>(),[busy,setBusy]=useState(false),[open,setOpen]=useState(false)
 async function load(){setBusy(true);setError(undefined);setData(undefined);try{setData(await orderHistory(order,AbortSignal.timeout(14000)));setOpen(true)}catch(e){setError(e instanceof IdentityError?e.status:503)}finally{setBusy(false)}}
 return <div>
 <Button busy={busy} onClick={()=>void load()}>{t.history}</Button>
 {error!==undefined&&<div role="alert"><Status tone="danger">{problem(new IdentityError(error),t)}</Status></div>}
 {open&&data&&<div>
 {data.uncertainty&&<p>{t.uncertainty}</p>}
 {data.compensated&&<p>{t.compensated}</p>}
 <h3>{t.statements}</h3>
 {data.statements.length===0?<p>{t.noStatements}</p>:data.statements.map(s=><p key={s.kind+s.status}>{t[s.kind]} · {t[s.status]} · {formatMoney(s.amount,locale)}{s.corrected?' · '+t.corrected+' · '+t.original+' '+formatMoney(s.original_amount,locale):''}</p>)}
 </div>}
 </div>
}

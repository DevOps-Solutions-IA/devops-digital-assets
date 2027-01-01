import {useEffect,useState} from 'react'
import {RefreshCw,ArrowLeft,ArrowRight} from 'lucide-react'
import {Button,Status} from './ui'
import {FundingPanel} from './wallets-ui'
import {HistoryPanel} from './documents-ui'
import type {Locale} from './i18n'
import {IdentityError} from './identity'
import {overview,orderPage,formatMoney} from './portal'
import type {Overview,OrderPage,OrderStatus} from './portal'
const es={heading:'Resumen de actividad',approved:'Órdenes aprobadas',loading:'Consultando datos de PostgreSQL',unavailable:'No fue posible consultar el portal. Los datos anteriores se ocultaron.',forbidden:'Consulta no autorizada. Verifica tus permisos.',expired:'Tu sesión ha expirado. Vuelve a iniciar sesión.',refresh:'Actualizar',restricted:'El detalle de órdenes requiere rol aprobador y MFA vigente.',orders:'Historial de órdenes',empty:'No hay órdenes para mostrar.',order:'Orden',quote:'Cotización',date:'Aprobación (UTC)',principal:'Principal',delivery:'Entrega',fee:'Comisión',total:'Total',state:'Estado',previous:'Anterior',next:'Siguiente',readOnly:'Solo lectura · laboratorio',network:'Red',RETURNED_LAB:'Devuelta (laboratorio)',REVIEW_REQUIRED:'Revisión requerida',COMPENSATED_LAB:'Compensada (laboratorio)',CANCELLED:'Cancelada',RECONCILED_LAB:'Conciliada (laboratorio)',SIMULATION_PENDING:'Simulación pendiente',AWAITING_WALLET_AND_FUNDING:'Pendiente de wallet y financiación'}
type Copy=Record<keyof typeof es,string>
const en:Copy={heading:'Activity overview',approved:'Approved orders',loading:'Retrieving PostgreSQL data',unavailable:'The portal could not be reached. Previous data was hidden.',forbidden:'Access denied. Check your permissions.',expired:'Your session has expired. Sign in again.',refresh:'Refresh',restricted:'Order details require the approver role and current MFA.',orders:'Order history',empty:'No orders to display.',order:'Order',quote:'Quote',date:'Approval (UTC)',principal:'Principal',delivery:'Delivery',fee:'Commission',total:'Total',state:'Status',previous:'Previous',next:'Next',readOnly:'Read only · laboratory',network:'Network',RETURNED_LAB:'Returned (laboratory)',REVIEW_REQUIRED:'Review required',COMPENSATED_LAB:'Compensated (laboratory)',CANCELLED:'Cancelled',RECONCILED_LAB:'Reconciled (laboratory)',SIMULATION_PENDING:'Simulation pending',AWAITING_WALLET_AND_FUNDING:'Awaiting wallet and funding'}
function tone(status:OrderStatus){return status==='REVIEW_REQUIRED'?'danger':status==='RECONCILED_LAB'?'success':status==='AWAITING_WALLET_AND_FUNDING'||status==='SIMULATION_PENDING'?'warning':'info'}
type Result={overview:Overview;page:OrderPage|null}
export function PortalDashboard({locale}:{locale:Locale}){
 const t=locale==='es'?es:en,[stack,setStack]=useState<string[]>(['0']),[refresh,setRefresh]=useState(0),[data,setData]=useState<Result>(),[error,setError]=useState<number>(),[busy,setBusy]=useState(true)
 const before=stack.at(-1)??'0'
 useEffect(()=>{
  let active=true;const ctrl=new AbortController(),timer=setTimeout(()=>ctrl.abort(),14000)
  setData(undefined);setError(undefined);setBusy(true)
  async function fetchData(){try{
    const o=await overview(ctrl.signal)
    const p=o.can_read_orders?await orderPage(before,ctrl.signal):null
    if(active)setData({overview:o,page:p})
   }catch(e){if(active)setError(e instanceof IdentityError?e.status:503)}
   finally{clearTimeout(timer);if(active)setBusy(false)}}
  void fetchData()
  return()=>{active=false;clearTimeout(timer);ctrl.abort()}
 },[before,refresh])
 function reload(){setData(undefined);setStack(['0']);setRefresh(v=>v+1)}
 return <section className="portal-dashboard" aria-label={t.heading}>
 <div className="portal-heading"><div><h2>{t.heading}</h2><p>{t.readOnly}</p></div><Button busy={busy} onClick={reload}><RefreshCw size={17} aria-hidden="true"/>{t.refresh}</Button></div>
 {busy?<div role="status"><Status tone="info">{t.loading}</Status></div>:error!==undefined?<div role="alert"><Status tone="danger">{error===401?t.expired:error===403?t.forbidden:t.unavailable}</Status></div>:data&&<>
 <div className="portal-summary"><span>{t.approved}</span><strong className="figures" data-testid="portal-order-count">{new Intl.NumberFormat(locale).format(BigInt(data.overview.approved_order_count))}</strong></div>
 {!data.overview.can_read_orders?<p>{t.restricted}</p>:<section className="portal-orders" aria-label={t.orders}><h2>{t.orders}</h2>
 {data.page?.items.length===0?<p>{t.empty}</p>:data.page?.items.map(item=><article className="portal-order" key={item.order_id} aria-label={t.order+' '+item.order_id}>
 <div className="portal-order-head"><div><strong>{t.order} #{item.order_id}</strong><p>{t.quote}: {item.quote_id}</p><p>{t.date}: {new Intl.DateTimeFormat(locale,{dateStyle:'medium',timeStyle:'short',timeZone:'UTC'}).format(new Date(item.approved_at*1000))}</p></div><Status tone={tone(item.status)}>{t[item.status]}</Status></div>
 <dl className="portal-money">{([{label:t.principal,value:item.principal},{label:t.fee,value:item.fee},{label:t.total,value:item.total},{label:t.delivery,value:item.delivery}]).map(x=><div key={x.label}><dt>{x.label}</dt><dd className="figures">{formatMoney(x.value,locale)}</dd>{x.value.network!=='FIAT'&&<small>{t.network}: {x.value.network}</small>}</div>)}</dl>
 <FundingPanel locale={locale} order={item.order_id}/>
 <HistoryPanel locale={locale} order={item.order_id}/>
 </article>)}
 {(stack.length>1||data.page?.next_before)&&<nav className="portal-pagination" aria-label={t.orders}><Button disabled={stack.length<2} onClick={()=>{setData(undefined);setStack(s=>s.slice(0,-1))}}><ArrowLeft size={16} aria-hidden="true"/>{t.previous}</Button><Button disabled={!data.page?.next_before} onClick={()=>{const next=data.page?.next_before;if(next){setData(undefined);setStack(s=>[...s,next])}}}>{t.next}<ArrowRight size={16} aria-hidden="true"/></Button></nav>}
 </section>}
 </>}
 </section>
}

import {useEffect,useRef,useState} from 'react'
import type {FormEvent} from 'react'
import {Button,Status,ConfirmDialog} from './ui'
import {IdentityError} from './identity'
import type {Role} from './identity'
import type {Locale} from './i18n'
import {formatMoney} from './portal'
import {getQuotes,getOptions,getQuote,requestQuote,acceptQuote,approveQuote,normalizeFiat,validRef} from './quotes'
import type {Quote,QuotePage,Options,QuoteStatus,Fiat,Target} from './quotes'
const es={title:'Cotizaciones',request:'Solicitar cotización',list:'Cotizaciones de tu organización',empty:'No hay cotizaciones.',refresh:'Actualizar cotizaciones',loading:'Consultando cotizaciones',lookup:'Referencia de cotización',view:'Consultar',newQuote:'Nueva solicitud',case:'Referencia de cumplimiento',wallet:'Wallet de destino',amount:'Importe principal (sin separadores de miles)',select:'Selecciona una opción',principal:'Principal',fee:'Comisión',total:'Total a financiar',delivery:'Activo a recibir',destination:'Wallet de destino',network:'Red',expiry:'Vence (UTC)',rate:'Comisión (puntos básicos)',accept:'Aceptar cotización',approve:'Aprobar cotización',cancel:'Cancelar',confirm:'Confirmar',confirmAccept:'Confirmar aceptación',confirmApprove:'Confirmar aprobación',accepted:'Cotización aceptada. Requiere aprobación separada.',approved:'Orden aprobada; pendiente de wallet y financiación:',bad:'Comprueba los datos de la solicitud.',denied:'Operación no autorizada, expirada o bloqueada por políticas.',conflict:'Conflicto de idempotencia. Consulta la lista antes de iniciar otra solicitud.',rateLimit:'Límite de consultas alcanzado. Espera y vuelve a consultar.',unavailable:'Servicio no disponible; consulta el estado antes de repetir. No se presupone ningún resultado.',mfa:'Se requiere MFA vigente para solicitar, aceptar o aprobar.',prev:'Cotizaciones anteriores',next:'Más cotizaciones',lab:'Laboratorio · Sin fondos reales',key:'Referencia de reintento',newIntent:'Iniciar otra solicitud',newWarning:'Comprueba que la solicitud anterior no está pendiente antes de generar una referencia nueva.',OFFERED:'Ofertada',ACCEPTED:'Aceptada',APPROVED:'Aprobada',EXPIRED:'Expirada'}
type Copy=Record<keyof typeof es,string>
const en:Copy={title:'Quotes',request:'Request quote',list:'Organization quotes',empty:'No quotes yet.',refresh:'Refresh quotes',loading:'Retrieving quotes',lookup:'Quote reference',view:'View quote',newQuote:'New request',case:'Compliance reference',wallet:'Destination wallet',amount:'Principal amount (no thousands separators)',select:'Select an option',principal:'Principal',fee:'Fee',total:'Total to fund',delivery:'Asset to receive',destination:'Destination wallet',network:'Network',expiry:'Expires (UTC)',rate:'Fee (basis points)',accept:'Accept quote',approve:'Approve quote',cancel:'Cancel',confirm:'Confirm',confirmAccept:'Confirm acceptance',confirmApprove:'Confirm approval',accepted:'Quote accepted. Separate approval required.',approved:'Order approved; awaiting wallet and funding:',bad:'Check the request inputs.',denied:'Operation unauthorized, expired or rejected by policy.',conflict:'Idempotency conflict. Check the list before starting another request.',rateLimit:'Request limit reached. Wait and check again.',unavailable:'Service unavailable; check status before retrying. No outcome is assumed.',mfa:'Current MFA is required to request, accept or approve.',prev:'Previous quotes',next:'More quotes',lab:'Laboratory · No real funds',key:'Retry reference',newIntent:'Start another request',newWarning:'Check that the previous request is not pending before generating a new reference.',OFFERED:'Offered',ACCEPTED:'Accepted',APPROVED:'Approved',EXPIRED:'Expired'}
const intentKey='dda-lab-quote-intent'
function readKey():string{try{return sessionStorage.getItem(intentKey)??''}catch{return ''}}
function getKey():string{const old=readKey();if(validRef(old))return old;const key=crypto.randomUUID();sessionStorage.setItem(intentKey,key);if(readKey()!==key)throw new Error('storage');return key}
function newKey(){sessionStorage.removeItem(intentKey)}
function iso(n:number,locale:Locale){return new Intl.DateTimeFormat(locale,{dateStyle:'medium',timeStyle:'short',timeZone:'UTC'}).format(new Date(n*1000))}
export type QuoteDraft={caseRef:string;wallet:string;amount:string}
export function QuotePanel({locale,role,mfa,draft,updateDraft}:{locale:Locale;role:Role;mfa:boolean;draft:QuoteDraft;updateDraft:(v:QuoteDraft)=>void}){
 const t=locale==='es'?es:en,operator=role==='CLIENT_OPERATOR',approver=role==='CLIENT_APPROVER'
 const [stack,setStack]=useState<string[]>(['']),[refresh,setRefresh]=useState(0),[page,setPage]=useState<QuotePage>(),[options,setOptions]=useState<Options>(),[loading,setLoading]=useState(true),[error,setError]=useState<number>()
 const [busy,setBusy]=useState(false),[message,setMessage]=useState(''),[ref,setRef]=useState(''),[selected,setSelected]=useState<Quote>(),[status,setStatus]=useState<QuoteStatus>(),[confirm,setConfirm]=useState<'accept'|'approve'|'new'|null>(null)
 const {caseRef,wallet,amount}=draft,[key,setKey]=useState(readKey),[complete,setComplete]=useState(false)
 const ctrlRef=useRef<AbortController|null>(null),active=useRef(true)
 const before=stack.at(-1)??''
 const chosenCase=options?.cases.find(x=>x.case_ref===caseRef),chosenWallet=options?.wallets.find(x=>x.wallet_ref===wallet)
 const expired=selected!==undefined&&selected.expires_at<=Math.floor(Date.now()/1000)
 useEffect(()=>{active.current=true;return()=>{active.current=false;ctrlRef.current?.abort()}},[])
 useEffect(()=>{
  if(!operator&&!approver)return
  let current=true;const ctrl=new AbortController(),timer=setTimeout(()=>ctrl.abort(),18000)
  setLoading(true);setPage(undefined);setOptions(undefined);setError(undefined);setSelected(undefined);setStatus(undefined)
  async function load(){try{
   const result=await getQuotes(before,ctrl.signal)
   const opts=operator&&mfa?await getOptions(ctrl.signal):undefined
   if(current){setPage(result);setOptions(opts)}
  }catch(e){if(current)setError(e instanceof IdentityError?e.status:503)}finally{clearTimeout(timer);if(current)setLoading(false)}}
  void load()
  return()=>{current=false;clearTimeout(timer);ctrl.abort()}
 },[before,refresh,operator,approver,mfa])
 function problem(e:unknown){const code=e instanceof IdentityError?e.status:503;setError(code);setSelected(undefined);setStatus(undefined);if(code===401||code===403||code>=500){setPage(undefined);setOptions(undefined)}}
 async function run(task:(s:AbortSignal)=>Promise<void>){
  if(busy||loading||ctrlRef.current)return
  const ctrl=new AbortController();ctrlRef.current=ctrl;const timeout=setTimeout(()=>ctrl.abort(),18000)
  setBusy(true);setError(undefined);setMessage('')
  try{await task(ctrl.signal)}catch(e){if(active.current)problem(e)}finally{clearTimeout(timeout);ctrlRef.current=null;if(active.current)setBusy(false)}
 }
 async function lookup(id:string){
  setRef(id);setSelected(undefined);setStatus(undefined)
  await run(async s=>{const q=await getQuote(id,s);if(active.current){setSelected(q);setStatus(page?.items.find(x=>x.quote_id===id)?.status)}})
 }
 async function submit(e:FormEvent){
  e.preventDefault();const minor=normalizeFiat(amount)
  if(!minor||!chosenCase||!chosenWallet){setError(400);return}
  const input={principal:{asset:chosenCase.asset as Fiat,minor_units:minor},target_asset:chosenWallet.asset as Target,case_ref:caseRef,wallet_ref:wallet}
  await run(async s=>{const k=getKey();setKey(k);const q=await requestQuote(input,k,s);if(active.current){setSelected(q);setRef(q.quote_id);setComplete(true);const listed=await getQuotes('',s);if(active.current){setPage(listed);setStatus(listed.items.find(x=>x.quote_id===q.quote_id)?.status);setStack([''])}}})
 }
 async function commit(){
  const action=confirm;setConfirm(null)
  if(action==='new'){try{newKey();setKey('');updateDraft({caseRef:'',wallet:'',amount:''});setComplete(false);setSelected(undefined);setStatus(undefined);setRefresh(v=>v+1)}catch{setError(503)}return}
  if(!selected||(!operator&&!approver))return
  const q=selected
  await run(async s=>{
   if(action==='accept'){await acceptQuote(q,s);if(active.current){setMessage(t.accepted);setStatus('ACCEPTED')}}
   else if(action==='approve'){const order=await approveQuote(q,s);if(active.current){setMessage(t.approved+' '+order);setStatus('APPROVED')}}
   if(active.current){const listed=await getQuotes(before,s);if(active.current)setPage(listed)}
  })
 }
 if(!operator&&!approver)return null
 const problemText=error===400?t.bad:error===401||error===403||error===422?t.denied:error===409?t.conflict:error===429?t.rateLimit:t.unavailable
 return <section className="portal-dashboard quotes-panel" aria-label={t.title}>
 <div className="portal-heading"><div><h2>{t.title}</h2><p>{t.lab}</p></div><Button disabled={busy||loading} onClick={()=>{setStack(['']);setRefresh(v=>v+1)}}>{t.refresh}</Button></div>
 {!mfa&&<p>{t.mfa}</p>}
 {loading&&<div role="status"><Status tone="info">{t.loading}</Status></div>}
 {error!==undefined&&<div role="alert"><Status tone="danger">{problemText}</Status></div>}
 {message&&<div role="status"><Status tone="success">{message}</Status></div>}
 {operator&&mfa&&options&&<section className="quote-form">
 <h3>{t.newQuote}</h3>
 <form onSubmit={submit}>
 <div className="quote-fields">
 <label>{t.case}<select value={caseRef} disabled={busy||complete} onChange={e=>updateDraft({...draft,caseRef:e.target.value})} required><option value="">{t.select}</option>{options.cases.map(c=><option key={c.case_ref} value={c.case_ref}>{c.case_ref} · {c.asset}</option>)}</select></label>
 <label>{t.wallet}<select value={wallet} disabled={busy||complete} onChange={e=>updateDraft({...draft,wallet:e.target.value})} required><option value="">{t.select}</option>{options.wallets.map(w=><option key={w.wallet_ref} value={w.wallet_ref}>{w.wallet_ref} · {w.asset}</option>)}</select></label>
 <label>{t.amount}<input value={amount} inputMode="decimal" placeholder={locale==='es'?'1000,00':'1000.00'} disabled={busy||complete} onChange={e=>updateDraft({...draft,amount:e.target.value})} required/></label>
 </div>{key&&<p className="quote-reference">{t.key}: {key}</p>}
 <div className="actions"><Button variant="primary" type="submit" disabled={loading||complete} busy={busy}>{t.request}</Button>{key&&<Button disabled={busy} onClick={()=>setConfirm('new')}>{t.newIntent}</Button>}</div></form>
 </section>}
 {page&&<section className="quote-list"><h3>{t.list}</h3>{page.items.length===0?<p>{t.empty}</p>:page.items.map(x=><div className="quote-row" key={x.quote_id}><div><strong>{x.quote_id}</strong><p>{t.expiry}: {iso(x.expires_at,locale)}</p><Status tone={x.status==='APPROVED'?'success':x.status==='EXPIRED'?'warning':'info'}>{t[x.status]}</Status></div><Button disabled={busy} aria-label={t.view+' '+x.quote_id} onClick={()=>void lookup(x.quote_id)}>{t.view}</Button></div>)}
 <div className="actions"><Button disabled={busy||stack.length<2} onClick={()=>setStack(s=>s.slice(0,-1))}>{t.prev}</Button><Button disabled={busy||!page.next_before} onClick={()=>{if(page.next_before)setStack(s=>[...s,page.next_before!])}}>{t.next}</Button></div></section>}
 <form className="quote-lookup" onSubmit={e=>{e.preventDefault();void lookup(ref)}}><label>{t.lookup}<input value={ref} onChange={e=>setRef(e.target.value)} disabled={busy}/></label><Button type="submit" disabled={!validRef(ref)||loading||busy}>{t.view}</Button></form>
 {selected&&<article className="portal-order quote-detail" aria-label={t.view+' '+selected.quote_id}>
 <div className="portal-order-head"><div><strong>{selected.quote_id}</strong><p>{t.destination}: {selected.wallet_ref}</p><p>{t.expiry}: {iso(selected.expires_at,locale)}</p><p>{t.rate}: {selected.fee_bps}</p></div>{status&&<Status tone={status==='APPROVED'?'success':'info'}>{t[status]}</Status>}</div>
 <dl className="portal-money">{[{label:t.principal,value:selected.principal},{label:t.fee,value:selected.fee},{label:t.total,value:selected.total},{label:t.delivery,value:selected.delivery}].map(x=><div key={x.label}><dt>{x.label}</dt><dd className="figures">{formatMoney(x.value,locale)}</dd>{x.value.network!=='FIAT'&&<small>{t.network}: {x.value.network}</small>}</div>)}</dl>
 <div className="actions">{operator&&mfa&&status!=='APPROVED'&&status!=='EXPIRED'&&status!=='ACCEPTED'&&<Button variant="primary" disabled={expired||busy} onClick={()=>setConfirm('accept')}>{t.accept}</Button>}{approver&&mfa&&status!=='APPROVED'&&status!=='EXPIRED'&&<Button variant="primary" disabled={expired||busy||status==='OFFERED'} onClick={()=>setConfirm('approve')}>{t.approve}</Button>}</div></article>}
 <ConfirmDialog open={confirm!==null} title={confirm==='new'?t.newIntent:confirm==='accept'?t.confirmAccept:t.confirmApprove} body={confirm==='new'?t.newWarning:selected?formatMoney(selected.total,locale)+' · '+formatMoney(selected.delivery,locale)+' · '+selected.wallet_ref+' · '+selected.delivery.network+' · '+iso(selected.expires_at,locale):''} cancel={t.cancel} confirm={t.confirm} onClose={()=>setConfirm(null)} onConfirm={()=>void commit()}/>
 </section>
}

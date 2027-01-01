import {useEffect,useState} from 'react'
import type {FormEvent} from 'react'
import {Link,Navigate,useLocation,useNavigate,useParams} from 'react-router'
import {Layers3,ShieldCheck,LogOut,Moon,Sun,Globe,RefreshCw,Building2} from 'lucide-react'
import {Button,Field,Status} from './ui'
import {PortalDashboard} from './portal-ui'
import {DocumentsPanel} from './documents-ui'
import {QuotePanel} from './quotes-ui'
import {WalletPanel} from './wallets-ui'
import {RegistrationPanel} from './registrations-ui'
import {NativeWalletPanel} from './native-wallets-ui'
import type {QuoteDraft} from './quotes-ui'
import {localeFromPath,initialTheme} from './i18n'
import type {Locale} from './i18n'
import {authorize,login,logout,session,IdentityError} from './identity'
import type {Scope,Session,Role} from './identity'
const es={title:'Acceso institucional',intro:'Inicia sesión con tu organización. La identidad se verifica mediante el emisor OIDC local.',organization:'Organización',orgPlaceholder:'Código de organización',continue:'Continuar con OIDC',required:'Introduce el código de organización.',denied:'No se pudo autorizar el acceso. Comprueba la organización o las credenciales.',unavailable:'El servicio de identidad no está disponible. Inténtalo de nuevo.',login:'Iniciar sesión',workspace:'Espacio institucional',client:'Portal de cliente',admin:'Centro de operaciones',session:'Sesión verificada',role:'Rol',mfa:'Verificación multifactor',yes:'Verificada',no:'No verificada',expires:'Expira',logout:'Cerrar sesión',forbidden:'Tu sesión no tiene permiso para acceder a este espacio.',check:'Comprobando acceso',retry:'Reintentar',back:'Volver al espacio institucional',guide:'Sistema de diseño',lab:'Laboratorio local · Fondos reales deshabilitados',limited:'El acceso autorizado se ha comprobado en PostgreSQL.',switchOrg:'Para cambiar de organización, cierra la sesión e inicia otra.',loginFirst:'Inicia sesión para continuar.',theme:'Cambiar tema',language:'Idioma',scope:'Acceso autorizado',logoutFirst:'Cierra la sesión existente antes de cambiar de organización.'}
type Dict=Record<keyof typeof es,string>
const en:Dict={title:'Institutional access',intro:'Sign in with your organization. Identity is verified through the local OIDC issuer.',organization:'Organization',orgPlaceholder:'Organization code',continue:'Continue with OIDC',required:'Enter the organization code.',denied:'Access could not be authorized. Check the organization or credentials.',unavailable:'Identity service is unavailable. Try again.',login:'Sign in',workspace:'Institutional workspace',client:'Client portal',admin:'Operations center',session:'Verified session',role:'Role',mfa:'Multifactor verification',yes:'Verified',no:'Not verified',expires:'Expires',logout:'Sign out',forbidden:'Your session does not have permission to access this workspace.',check:'Checking access',retry:'Retry',back:'Back to institutional workspace',guide:'Design system',lab:'Local laboratory · Real funds disabled',limited:'Authorized access has been checked in PostgreSQL.',switchOrg:'To change organizations, sign out and sign in again.',loginFirst:'Sign in to continue.',theme:'Change theme',language:'Language',scope:'Authorized access',logoutFirst:'Sign out of the existing session before changing organizations.'}
const roleNames:Record<Locale,Record<Role,string>>={
 es:{CLIENT_VIEWER:'Consulta cliente',CLIENT_OPERATOR:'Operador cliente',CLIENT_APPROVER:'Aprobador cliente',COMPLIANCE_REVIEWER:'Revisor de cumplimiento',FINANCE_OPERATOR:'Operador financiero',PLATFORM_AUDITOR:'Auditor de plataforma'},
 en:{CLIENT_VIEWER:'Client viewer',CLIENT_OPERATOR:'Client operator',CLIENT_APPROVER:'Client approver',COMPLIANCE_REVIEWER:'Compliance reviewer',FINANCE_OPERATOR:'Finance operator',PLATFORM_AUDITOR:'Platform auditor'}
}
function problem(e:unknown,t:Dict){return e instanceof IdentityError?(e.status===403?t.denied:e.status===409?t.logoutFirst:t.unavailable):t.unavailable}
function useIdentityLocale(){
 const loc=useLocation(),nav=useNavigate(),locale=localeFromPath(loc.pathname),t=locale==='es'?es:en
 const [theme,setTheme]=useState(initialTheme)
 useEffect(()=>{document.documentElement.lang=locale;document.title='DevOps Digital Assets — '+t.title;try{localStorage.setItem('dda-locale',locale)}catch{/* optional */}},[locale,t.title])
 useEffect(()=>{document.documentElement.dataset.theme=theme;try{localStorage.setItem('dda-theme',theme)}catch{/* optional */}},[theme])
 return {locale,t,theme,setTheme,change:(l:Locale)=>nav('/'+l+'/'+loc.pathname.split('/').slice(2).join('/')+loc.search)}
}
function Shell({children}:{children:React.ReactNode}){
 const {locale,t,theme,setTheme,change}=useIdentityLocale()
 return <div className="identity-shell"><header className="identity-top"><Link to={'/'+locale+'/workspace'} className="brand identity-brand"><span className="brand-mark"><Layers3 size={23} aria-hidden="true"/></span><div><strong>DEVOPS</strong><span>Digital Assets</span></div></Link><div className="toolbar"><div className="lang-control" role="group" aria-label={t.language}><Globe size={16} aria-hidden="true"/><button type="button" aria-pressed={locale==='es'} onClick={()=>change('es')}>ES</button><button type="button" aria-pressed={locale==='en'} onClick={()=>change('en')}>EN</button></div><Button variant="ghost" aria-label={t.theme} onClick={()=>setTheme(theme==='light'?'dark':'light')}>{theme==='light'?<Moon size={19} aria-hidden="true"/>:<Sun size={19} aria-hidden="true"/>}</Button></div></header><main className="identity-main">{children}</main><footer className="identity-footer"><ShieldCheck size={16} aria-hidden="true"/>{t.lab}<Link to={'/'+locale+'/design-system'}>{t.guide}</Link></footer></div>
}
export function Login(){
 const loc=useLocation(),locale=localeFromPath(loc.pathname),t=locale==='es'?es:en
 const [tenant,setTenant]=useState(''),[error,setError]=useState(false),[failed,setFailed]=useState(false),[busy,setBusy]=useState(false),[code,setCode]=useState<number>()
 const callbackFailed=new URLSearchParams(loc.search).get('failed')==='1'
 async function submit(e:FormEvent){
  e.preventDefault();setError(!/^[A-Za-z0-9_-]{1,128}$/.test(tenant));if(!/^[A-Za-z0-9_-]{1,128}$/.test(tenant))return
  setBusy(true);setFailed(false);setCode(undefined)
  try{await login(tenant,locale)}catch(e){setFailed(true);if(e instanceof IdentityError)setCode(e.status);setBusy(false)}
 }
 return <Shell><section className="panel identity-login"><div className="brand-mark"><ShieldCheck size={22} aria-hidden="true"/></div><h1>{t.title}</h1><p>{t.intro}</p><form onSubmit={submit} noValidate><Field label={t.organization} value={tenant} onChange={v=>{setTenant(v);setError(false)}} placeholder={t.orgPlaceholder} error={error?t.required:undefined}/>{(failed||callbackFailed)&&<div role="alert"><Status tone="danger">{callbackFailed&&!failed?t.denied:problem(new IdentityError(code??503),t)}</Status></div>}<Button variant="primary" busy={busy} type="submit">{t.continue}</Button></form></section></Shell>
}
export function Workspace(){
 const loc=useLocation(),nav=useNavigate(),locale=localeFromPath(loc.pathname),t=locale==='es'?es:en
 const {area}=useParams(),scope:Scope|undefined=area==='client'||area==='admin'?area:undefined
 const [draft,setDraft]=useState<{scope:string;values:QuoteDraft}>()
 const [value,setValue]=useState<Session>(),[outcome,setOutcome]=useState<'loading'|'ready'|'unauthenticated'|'forbidden'|'unavailable'>('loading'),[attempt,setAttempt]=useState(0),[loggingOut,setLoggingOut]=useState(false),[logoutError,setLogoutError]=useState(false)
 useEffect(()=>{
  let active=true;const ctrl=new AbortController();setValue(undefined);setOutcome('loading')
  const timer=setTimeout(()=>ctrl.abort(),9000)
  async function check(){try{
   const result=await session(ctrl.signal)
   if(scope){const authorized=await authorize(scope,ctrl.signal);if(authorized.tenant!==result.tenant)throw new IdentityError(403)}
   if(active){setValue(result);setOutcome('ready')}
  }catch(e){if(active){setDraft(undefined);setOutcome(e instanceof IdentityError&&e.status===401?'unauthenticated':e instanceof IdentityError&&e.status===403?'forbidden':'unavailable')}}finally{clearTimeout(timer)}}
  void check()
  // Revalidate on focus and after a bounded interval; expired/revoked state is never a durable browser authority.
  const validate=()=>setAttempt(a=>a+1)
  window.addEventListener('focus',validate)
  const refresh=setInterval(validate,30000)
  return()=>{active=false;ctrl.abort();clearTimeout(timer);clearInterval(refresh);window.removeEventListener('focus',validate)}
 },[scope,attempt])
 async function signout(){setLoggingOut(true);setLogoutError(false);try{await logout();setDraft(undefined);nav('/'+locale+'/login',{replace:true})}catch{setLogoutError(true);setLoggingOut(false)}}
 if(area&&!scope)return <Navigate to={'/'+locale+'/workspace'} replace/>
 if(outcome==='unauthenticated')return <Navigate to={'/'+locale+'/login'} replace/>
 return <Shell><section className="panel identity-workspace"><h1>{scope?t[scope]:t.workspace}</h1>
 {outcome==='loading'?<div role="status"><Status tone="info">{t.check}</Status></div>:outcome==='forbidden'?<><div role="alert"><Status tone="danger">{t.forbidden}</Status></div><Link className="button button--secondary" to={'/'+locale+'/workspace'}>{t.back}</Link></>:outcome==='unavailable'?<><div role="alert"><Status tone="danger">{t.unavailable}</Status></div><Button onClick={()=>setAttempt(a=>a+1)}><RefreshCw size={16}/>{t.retry}</Button></>:value&&<>
 <div role="status"><Status tone="success">{scope?t.scope:t.session}</Status></div>
 <dl className="identity-details"><div><dt>{t.organization}</dt><dd><Building2 size={16} aria-hidden="true"/>{value.tenant}</dd></div><div><dt>{t.role}</dt><dd>{roleNames[locale][value.role]}</dd></div><div><dt>{t.mfa}</dt><dd>{value.mfa?t.yes:t.no}</dd></div><div><dt>{t.expires}</dt><dd>{new Intl.DateTimeFormat(locale,{dateStyle:'medium',timeStyle:'short',timeZone:'UTC'}).format(new Date(value.expires_at*1000))} UTC</dd></div></dl>
 {scope==='client'&&<><PortalDashboard key={value.tenant+':'+value.role} locale={locale}/><DocumentsPanel key={value.tenant+':'+value.role+':documents'} locale={locale}/><WalletPanel key={value.tenant+':'+value.role+':wallets'} locale={locale} role={value.role} mfa={value.mfa}/>{['CLIENT_OPERATOR','CLIENT_APPROVER'].includes(value.role)&&<RegistrationPanel key={value.tenant+':'+value.role+':registration'} locale={locale} operator={value.role==='CLIENT_OPERATOR'&&value.mfa}/>}<NativeWalletPanel key={value.tenant+':'+value.role+':native'} locale={locale} operator={value.role==='CLIENT_OPERATOR'&&value.mfa}/><QuotePanel key={value.tenant+':'+value.role+':quotes'} locale={locale} role={value.role} mfa={value.mfa} draft={draft?.scope===value.tenant+':'+value.role?draft.values:{caseRef:'',wallet:'',amount:''}} updateDraft={values=>setDraft({scope:value.tenant+':'+value.role,values})}/></>}
 {scope==='admin'&&value.role==='COMPLIANCE_REVIEWER'&&value.mfa&&<><RegistrationPanel key={value.tenant+':review'} locale={locale} review/><NativeWalletPanel key={value.tenant+':native-review'} locale={locale} review/></>}
 {scope?<><p>{t.limited}</p><Link className="button button--secondary" to={'/'+locale+'/workspace'}>{t.back}</Link></>:<nav className="identity-links" aria-label={t.workspace}>{value.client&&<Link className="button button--primary" to={'/'+locale+'/workspace/client'}>{t.client}</Link>}{value.admin&&<Link className="button button--primary" to={'/'+locale+'/workspace/admin'}>{t.admin}</Link>}</nav>}
 <p>{t.switchOrg}</p>{logoutError&&<div role="alert"><Status tone="danger">{t.unavailable}</Status></div>}<Button onClick={signout} busy={loggingOut}><LogOut size={16} aria-hidden="true"/>{t.logout}</Button>
 </>}</section></Shell>
}

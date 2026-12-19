import {StrictMode,useEffect,useRef,useState} from 'react'
import type {FormEvent} from 'react'
import {createRoot} from 'react-dom/client'
import {BrowserRouter, Link, Navigate, Route, Routes, useLocation,useNavigate} from 'react-router'
import {MotionConfig,motion} from 'motion/react'
import {Activity,Layers3,Palette,Sun,Moon,Globe,RefreshCw,Copy,Check,ArrowDownUp,Search,ShieldCheck} from 'lucide-react'
import {catalogs,localeFromPath,initialTheme,preferredLocale} from './i18n'
import type {Dictionary} from './i18n'
import {getHealth} from './health'
import {Button,Field,Status,Tabs,ConfirmDialog} from './ui'
import type {Tone} from './ui'
import {Login,Workspace} from './identity-ui'
import './style.css'

const tokens = [
 {name:'--color-brand-green',value:'#9FFF00',key:'accent'},
 {name:'--color-base',value:'#EDEEF5',key:'surface'},
 {name:'--color-text',value:'#1A1A1A',key:'ink'}
] as const
const tones=['success','warning','danger','info'] as const
function Section({title,description,children}: {title:string;description:string;children:React.ReactNode}){
 return <section className="panel"><div className="panel-heading"><h2>{title}</h2><p>{description}</p></div>{children}</section>
}
function HealthPanel({t,locale}: {t:Dictionary;locale:'es'|'en'}){
 const [status,setStatus]=useState<'loading'|'ready'|'unavailable'>('loading');const [attempt,setAttempt]=useState(0)
 useEffect(()=>{let active=true;const controller=new AbortController();const timer=setTimeout(()=>controller.abort(),4500);setStatus('loading');getHealth(locale,controller.signal).then(()=>{if(active)setStatus('ready')}).catch(()=>{if(active)setStatus('unavailable')}).finally(()=>clearTimeout(timer));return()=>{active=false;clearTimeout(timer);controller.abort()}},[locale,attempt])
 const tone:Tone=status==='ready'?'success':status==='loading'?'info':'danger'
 return <Section title={t.backend} description={t.healthDescription}><div className="health-line"><div role="status" aria-live="polite"><Status tone={tone}>{status==='ready'?t.ready:status==='loading'?t.checking:t.unavailable}</Status></div><Button onClick={()=>setAttempt(a=>a+1)} busy={status==='loading'}><RefreshCw size={16} aria-hidden="true"/>{t.refresh}</Button></div></Section>
}
function DesignSystem(){
 const loc=useLocation();const nav=useNavigate();const locale=localeFromPath(loc.pathname);const t=catalogs[locale]
 const [theme,setTheme]=useState(initialTheme);const [sample,setSample]=useState('');const [kind,setKind]=useState('action');const [error,setError]=useState(false)
 const [notice,setNotice]=useState<keyof Dictionary|''>('');const [open,setOpen]=useState(false);const [query,setQuery]=useState('');const [descending,setDescending]=useState(false)
 const trigger=useRef<HTMLButtonElement|null>(null)
 const section=['#foundations','#components','#laboratory'].includes(loc.hash)?loc.hash:'#foundations'
 useEffect(()=>{if(['#foundations','#components','#laboratory'].includes(loc.hash))document.getElementById(loc.hash.slice(1))?.scrollIntoView()},[loc.hash])
 useEffect(()=>{document.documentElement.lang=locale;document.title='DevOps Digital Assets — '+t.guide;try{localStorage.setItem('dda-locale',locale)}catch{/* storage is optional */}},[locale,t.guide])
 useEffect(()=>{document.documentElement.dataset.theme=theme;try{localStorage.setItem('dda-theme',theme)}catch{/* storage is optional */}},[theme])
 function submit(e:FormEvent){e.preventDefault();const invalid=!sample.trim();setError(invalid);if(!invalid)setNotice('saved')}
 async function copy(){try{await navigator.clipboard.writeText('#9FFF00');setNotice('copied')}catch{setNotice('copyFailed')}}
 const rows=tokens.filter(x=>(x.name+' '+x.value+' '+t[x.key]).toLowerCase().includes(query.toLowerCase())).sort((a,b)=>descending?b.name.localeCompare(a.name):a.name.localeCompare(b.name))
 function close(){setOpen(false);requestAnimationFrame(()=>trigger.current?.focus())}
 return <MotionConfig reducedMotion="user"><a href="#main" className="skip">{t.skip}</a><div className="workspace">
 <aside className="sidebar"><div className="brand"><span className="brand-mark" aria-hidden="true"><Layers3 size={23}/></span><div><strong>DEVOPS</strong><span>{t.product}</span></div></div><nav aria-label={t.guide}><Link className={section==='#foundations'?'nav-link current':'nav-link'} aria-current={section==='#foundations'?'location':undefined} to={{pathname:loc.pathname,hash:'#foundations'}}><Palette size={18} aria-hidden="true"/>{t.overview}</Link><Link className={section==='#components'?'nav-link current':'nav-link'} aria-current={section==='#components'?'location':undefined} to={{pathname:loc.pathname,hash:'#components'}}><Layers3 size={18} aria-hidden="true"/>{t.components}</Link><Link className={section==='#laboratory'?'nav-link current':'nav-link'} aria-current={section==='#laboratory'?'location':undefined} to={{pathname:loc.pathname,hash:'#laboratory'}}><Activity size={18} aria-hidden="true"/>{t.status}</Link></nav><div className="sidebar-footer"><ShieldCheck size={17} aria-hidden="true"/>{t.laboratory}<span>{t.noFunds}</span></div></aside>
 <div className="main-shell"><header className="topbar"><div className="breadcrumb">{t.guide}</div><div className="toolbar"><div className="lang-control" role="group" aria-label={t.language}><Globe size={16} aria-hidden="true"/><button type="button" aria-pressed={locale==='es'} onClick={()=>nav({pathname:'/es/design-system',hash:loc.hash})}>ES</button><button type="button" aria-pressed={locale==='en'} onClick={()=>nav({pathname:'/en/design-system',hash:loc.hash})}>EN</button></div><Button variant="ghost" aria-label={theme==='light'?t.dark:t.light} onClick={()=>setTheme(theme==='light'?'dark':'light')}>{theme==='light'?<Moon size={19} aria-hidden="true"/>:<Sun size={19} aria-hidden="true"/>}</Button></div></header>
 <main id="main" tabIndex={-1}>
 <motion.div className="page-title" initial={{opacity:0,y:4}} animate={{opacity:1,y:0}} transition={{duration:.18}}><div><h1>{t.guide}</h1><p>{t.intro}</p></div><Status tone="info">{t.laboratory}</Status></motion.div>
 <div id="foundations" className="grid-two section-grid">
 <Section title={t.palette} description={t.paletteDescription}><div className="swatches">{tokens.map(x=><div key={x.name} className="swatch"><div style={{background:x.value}} className="swatch-color" aria-hidden="true"/><strong>{t[x.key]}</strong><code>{x.value}</code></div>)}</div><Tabs labels={[t.tabColors,t.tabStates]} panels={[<p>{t.tokenDetails}</p>,<div className="badges">{tones.map(x=><Status key={x} tone={x}>{t[x]}</Status>)}</div>]}/></Section>
 <Section title={t.typography} description={t.typeDescription}><div className="type-sample"><h3>{t.headingExample}</h3><p>{t.bodyExample}</p><div className="figures" aria-label="0123456789">0123456789</div><small>{t.typographyNote}</small></div></Section>
 </div>
 <div id="components" className="grid-two section-grid">
 <Section title={t.buttons} description={t.buttonsDescription}><div className="actions"><Button variant="primary" onClick={()=>setNotice('primary')}>{t.primary}<Check size={16} aria-hidden="true"/></Button><Button onClick={()=>setNotice('secondary')}>{t.secondary}</Button><Button variant="ghost" onClick={copy}><Copy size={16} aria-hidden="true"/>{t.copy}</Button><Button disabled>{t.disabled}</Button></div><div className="badges">{tones.map(x=><Status key={x} tone={x}>{t[x]}</Status>)}</div></Section>
 <Section title={t.form} description={t.formDescription}><form onSubmit={submit} noValidate><Field label={t.label} placeholder={t.placeholder} value={sample} error={error?t.required:undefined} onChange={v=>{setSample(v);setError(false)}}/><label className="field">{t.choose}<select value={kind} onChange={e=>setKind(e.target.value)}><option value="action">{t.optionAction}</option><option value="input">{t.optionInput}</option><option value="feedback">{t.optionFeedback}</option></select></label><div className="actions"><Button type="submit" variant="primary">{t.save}</Button><Button onClick={()=>{setSample('');setKind('action');setError(false);setNotice('')}}>{t.clear}</Button></div></form></Section>
 <Section title={t.feedback} description={t.feedbackDescription}><div className="notice"><Status tone="info">{t.noTransactions}</Status></div><Button onClick={e=>{trigger.current=e.currentTarget;setOpen(true)}}>{t.openDialog}</Button><div className="feedback-output" role="status" aria-live="polite">{notice?t[notice]:''}</div><ConfirmDialog open={open} title={t.dialogTitle} body={t.dialogBody} cancel={t.cancel} confirm={t.confirm} onClose={close} onConfirm={()=>{setNotice('confirmed');close()}}/></Section>
 <div id="laboratory"><HealthPanel t={t} locale={locale}/></div>
 </div>
 <Section title={t.tokens} description={t.tableCaption}><div className="filter"><Search size={18} aria-hidden="true"/><label className="sr-only" htmlFor="filter">{t.search}</label><input id="filter" value={query} onChange={e=>setQuery(e.target.value)} placeholder={t.search}/></div><div className="table-wrap"><table><caption className="sr-only">{t.tableCaption}</caption><thead><tr><th scope="col" aria-sort={descending?'descending':'ascending'}><button type="button" className="sort" onClick={()=>setDescending(x=>!x)}>{t.name}<ArrowDownUp size={15} aria-label={t.sort}/></button></th><th scope="col">{t.value}</th></tr></thead><tbody>{rows.map(x=><tr key={x.name}><td><strong>{t[x.key]}</strong><code>{x.name}</code></td><td className="figures"><span className="dot" style={{background:x.value}} aria-hidden="true"/>{x.value}</td></tr>)}{!rows.length&&<tr><td colSpan={2}>{t.empty}</td></tr>}</tbody></table></div></Section>
 <footer>{t.noFunds} · {t.laboratory}</footer>
 </main></div></div></MotionConfig>
}
const root=document.getElementById('root');if(!root)throw new Error('root missing')
createRoot(root).render(<StrictMode><BrowserRouter><Routes><Route path="/es/design-system" element={<DesignSystem/>}/><Route path="/en/design-system" element={<DesignSystem/>}/><Route path="/es/login" element={<Login/>}/><Route path="/en/login" element={<Login/>}/><Route path="/es/workspace/:area?" element={<Workspace/>}/><Route path="/en/workspace/:area?" element={<Workspace/>}/><Route path="*" element={<Navigate to={`/${preferredLocale()}/login`} replace/>}/></Routes></BrowserRouter></StrictMode>)

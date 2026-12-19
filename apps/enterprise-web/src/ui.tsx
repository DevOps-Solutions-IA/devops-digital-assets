import {useEffect,useId,useRef,useState} from 'react'
import type {ButtonHTMLAttributes,ReactNode,KeyboardEvent} from 'react'
import {CheckCircle2,AlertTriangle,XCircle,Info,LoaderCircle} from 'lucide-react'
export function Button({variant='secondary',busy=false,children,className='',disabled,...props}:ButtonHTMLAttributes<HTMLButtonElement>&{variant?:'primary'|'secondary'|'ghost'|'danger';busy?:boolean}) {
  return <button type="button" {...props} className={`button button--${variant} ${className}`} disabled={disabled||busy} aria-busy={busy||undefined}>{busy&&<LoaderCircle className="spin" size={17} aria-hidden="true"/>}{children}</button>
}
export type Tone='success'|'warning'|'danger'|'info'
const icons={success:CheckCircle2,warning:AlertTriangle,danger:XCircle,info:Info}
export function Status({tone,children}: {tone:Tone;children:ReactNode}) {
  const Icon=icons[tone];return <span className={`status status--${tone}`}><Icon size={15} aria-hidden="true"/>{children}</span>
}
export function Field({label,error,value,onChange,placeholder}: {label:string;error?:string;value:string;onChange:(v:string)=>void;placeholder:string}) {
 const id=useId();return <div className="field"><label htmlFor={id}>{label}</label><input id={id} value={value} onChange={e=>onChange(e.target.value)} placeholder={placeholder} aria-invalid={!!error} aria-describedby={error?id+'-err':undefined}/>{error&&<span role="alert" id={id+'-err'} className="field-error">{error}</span>}</div>
}
export function Tabs({labels,panels}: {labels:[string,string];panels:[ReactNode,ReactNode]}) {
 const [active,setActive]=useState(0);const id=useId();const refs=useRef<(HTMLButtonElement|null)[]>([])
 function key(e:KeyboardEvent<HTMLButtonElement>,index:number){if(!['ArrowLeft','ArrowRight','Home','End'].includes(e.key))return;e.preventDefault();const next=e.key==='Home'?0:e.key==='End'?1:1-index;setActive(next);refs.current[next]?.focus()}
 return <div><div className="tabs" role="tablist" aria-label={labels.join(' / ')}>{labels.map((label,index)=><button key={index} ref={el=>{refs.current[index]=el}} role="tab" type="button" id={id+'-tab-'+index} aria-controls={id+'-panel-'+index} aria-selected={active===index} tabIndex={active===index?0:-1} onClick={()=>setActive(index)} onKeyDown={e=>key(e,index)}>{label}</button>)}</div>{panels.map((panel,index)=><div key={index} role="tabpanel" tabIndex={0} id={id+'-panel-'+index} aria-labelledby={id+'-tab-'+index} hidden={active!==index} className="tab-panel">{panel}</div>)}</div>
}
export function ConfirmDialog({open,title,body,cancel,confirm,onClose,onConfirm}: {open:boolean;title:string;body:string;cancel:string;confirm:string;onClose:()=>void;onConfirm:()=>void}) {
 const ref=useRef<HTMLDialogElement>(null);const id=useId()
 useEffect(()=>{const d=ref.current;if(!d)return;if(open&&!d.open)d.showModal();if(!open&&d.open)d.close()},[open])
 return <dialog ref={ref} aria-labelledby={id+'-title'} aria-describedby={id+'-body'} onCancel={e=>{e.preventDefault();onClose()}} onClose={onClose}><h2 id={id+'-title'}>{title}</h2><p id={id+'-body'}>{body}</p><div className="actions dialog-actions"><Button onClick={onClose} autoFocus>{cancel}</Button><Button variant="primary" onClick={onConfirm}>{confirm}</Button></div></dialog>
}

import type {Locale} from './i18n'
export const roles=['CLIENT_VIEWER','CLIENT_OPERATOR','CLIENT_APPROVER','COMPLIANCE_REVIEWER','FINANCE_OPERATOR','PLATFORM_AUDITOR'] as const
export type Role=typeof roles[number]
export type Session={tenant:string;role:Role;mfa:boolean;expires_at:number;client:boolean;admin:boolean}
export type Scope='client'|'admin'
export class IdentityError extends Error {constructor(readonly status:number){super('identity request failed')}}
function record(v:unknown):v is Record<string,unknown>{return !!v&&typeof v==='object'&&!Array.isArray(v)}
export function parseSession(v:unknown):Session {
 if(!record(v)||Object.keys(v).sort().join(',')!=='admin,client,expires_at,mfa,role,tenant'||typeof v.tenant!=='string'||!v.tenant||!roles.includes(v.role as Role)||typeof v.mfa!=='boolean'||typeof v.client!=='boolean'||typeof v.admin!=='boolean'||typeof v.expires_at!=='number'||!Number.isSafeInteger(v.expires_at))throw new IdentityError(503)
 const clientRole=(v.role as Role).startsWith('CLIENT_')
 if(v.client!==clientRole||v.admin!==(!clientRole&&v.mfa)||v.expires_at<=0||v.tenant.length>128)throw new IdentityError(503)
 return {tenant:v.tenant,role:v.role as Role,mfa:v.mfa,expires_at:v.expires_at,client:v.client,admin:v.admin}
}
async function request(path:string,body?:object,signal?:AbortSignal):Promise<unknown>{
 const r=await fetch('/portal-api/'+path,{method:body?'POST':'GET',headers:body?{'Content-Type':'application/json'}:undefined,body:body?JSON.stringify(body):undefined,cache:'no-store',credentials:'same-origin',signal})
 if(!r.ok)throw new IdentityError(r.status)
 return await r.json()
}
export async function login(tenant:string,locale:Locale):Promise<void>{
 const v=await request('login',{tenant,locale})
 if(!record(v)||Object.keys(v).join(',')!=='authorization_url'||typeof v.authorization_url!=='string')throw new IdentityError(503)
 const url=new URL(v.authorization_url)
 if(url.origin!=='http://127.0.0.1:55486'||url.pathname!=='/auth'||url.username||url.password||url.hash)throw new IdentityError(503)
 window.location.assign(url.href)
}
export async function session(signal?:AbortSignal):Promise<Session>{return parseSession(await request('session',undefined,signal))}
export async function authorize(scope:Scope,signal?:AbortSignal):Promise<{scope:Scope;tenant:string}>{
 const v=await request('access/'+scope,undefined,signal)
 if(!record(v)||Object.keys(v).sort().join(',')!=='scope,tenant'||v.scope!==scope||typeof v.tenant!=='string')throw new IdentityError(503)
 return {scope,tenant:v.tenant}
}
export async function logout():Promise<void>{const v=await request('logout',{});if(!record(v)||v.logged_out!==true)throw new IdentityError(503)}

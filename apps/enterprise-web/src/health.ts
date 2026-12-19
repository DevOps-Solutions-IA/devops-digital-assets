export type Health = { status:'ready'; mode:'LAB_ONLY'; real_funds:false }
export function isHealth(value:unknown):value is Health {
  if (!value || typeof value!=='object') return false
  const x=value as Record<string,unknown>
  return Object.keys(x).length===3 && x.status==='ready' && x.mode==='LAB_ONLY' && x.real_funds===false
}
export async function getHealth(locale:'en'|'es',signal:AbortSignal):Promise<Health> {
  const response=await fetch('/v1/health',{headers:{'Accept-Language':locale},cache:'no-store',credentials:'same-origin',signal})
  if (!response.ok) throw new Error('UNAVAILABLE')
  const value:unknown=await response.json()
  if (!isHealth(value)) throw new Error('INVALID_HEALTH')
  return value
}

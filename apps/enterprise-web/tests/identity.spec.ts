import {test,expect,request} from '@playwright/test'
import type {Page} from '@playwright/test'
import {createPrivateKey,sign} from 'node:crypto'
import {execFileSync} from 'node:child_process'
const password=process.env.DDA_PASSWORD
const second=process.env.DDA_SECOND
if(!password||!second)throw new Error('isolated synthetic identity fixture required')
const root='http://127.0.0.1:55502'
async function login(page:Page,tenant:string,elevated=false,locale:'es'|'en'='es'){
 await page.goto('/'+locale+'/login')
 await page.getByLabel(locale==='es'?'Organización':'Organization',{exact:true}).fill(tenant)
 await page.getByRole('button',{name:locale==='es'?'Continuar con OIDC':'Continue with OIDC'}).click()
 await expect(page).toHaveURL(/^http:\/\/127\.0\.0\.1:55486\/interaction\//)
 await page.locator('input[name=password]').fill(password!)
 if(elevated){
  await page.locator('summary').click()
  const challenge=await page.locator('code').innerText()
  if(!/^[0-9a-f]{64}$/.test(challenge))throw new Error('invalid fixture challenge')
  const key=createPrivateKey({format:'der',type:'pkcs8',key:Buffer.from('302e020100300506032b657004220420'+second,'hex')})
  const proof=sign(null,Buffer.from('DDA_LAB_LOGIN_V1:'+challenge),key).toString('base64')
  await page.locator('input[name=proof]').fill(proof)
 }
 await page.getByRole('button',{name:/^(Continuar|Continue)$/}).click()
 await expect.poll(async()=>page.url().startsWith(root+'/')||await page.getByRole('heading',{name:/^(Autorizar acceso|Authorize access)$/}).isVisible(),{timeout:10000}).toBe(true)
 for(let i=0;i<4;i++){
  if(page.url().startsWith(root+'/'))break
  const consent=page.getByRole('heading',{name:/^(Autorizar acceso|Authorize access)$/})
  await expect(consent).toBeVisible({timeout:8000})
  const previous=page.url()
  await page.getByRole('button',{name:/^(Continuar|Continue)$/}).click()
  await expect.poll(()=>page.url(),{timeout:8000}).not.toBe(previous)
 }
 await expect(page).toHaveURL(root+'/'+locale+'/workspace')
}
function sql(statement:string){
 execFileSync('/usr/lib/postgresql/18/bin/psql',['-X','-qAt','-v','ON_ERROR_STOP=1','-c',statement],{stdio:'ignore'})
}
test('client login, cookie isolation, client navigation, cross-role denial, bilingual logout and replay denial',async({page})=>{
 await page.goto('/es/workspace/client')
 await expect(page).toHaveURL(root+'/es/login')
 await login(page,'a')
 await expect(page.getByText('Operador cliente',{exact:true})).toBeVisible()
 if(process.env.DDA_U02_SCREENSHOTS)await page.screenshot({path:process.env.DDA_U02_SCREENSHOTS+'/u02-client-desktop.png',fullPage:true})
 await expect(page.getByRole('link',{name:'Centro de operaciones'})).toHaveCount(0)
 const r=await page.request.get('/portal-api/session');expect(r.status()).toBe(200)
 const context=await r.json()
 expect(Object.keys(context).sort()).toEqual(['admin','client','expires_at','mfa','role','tenant'])
 expect(context.tenant==='a'&&context.client===true&&context.admin===false&&context.mfa===false).toBe(true)
 const c=(await page.context().cookies()).find(x=>x.name==='dda_web')
 expect(Boolean(c?.httpOnly&&c.path==='/portal-api'&&c.sameSite==='Lax')).toBe(true)
 expect(await page.evaluate(()=>document.cookie.includes('dda_web')||Object.keys(localStorage).some(k=>/token|session|verifier/i.test(k))||Object.keys(sessionStorage).length!==0)).toBe(false)
 await page.getByRole('link',{name:'Portal de cliente'}).click()
 await expect(page.getByText('Acceso autorizado',{exact:true})).toBeVisible()
 expect((await page.request.get('/portal-api/access/admin')).status()).toBe(403)
 expect((await page.request.get('/portal-api/session?tenant=b')).status()).toBe(400)
 await page.goto('/es/workspace/admin')
 await expect(page.getByRole('alert')).toContainText('Tu sesión no tiene permiso')
 await page.getByRole('link',{name:'Volver al espacio institucional'}).click()
 await page.getByRole('button',{name:'EN',exact:true}).click()
 await expect(page.getByText('Client operator',{exact:true})).toBeVisible()
 await page.getByRole('button',{name:'Sign out'}).click()
 await expect(page).toHaveURL(root+'/en/login')
 expect((await page.request.get('/portal-api/session',{headers:{Cookie:'dda_web='+c!.value}})).status()).toBe(401)
})
test('MFA is enforced for admin permission; real revocation invalidates browser handle',async({page})=>{
 await login(page,'b',false,'en')
 await expect(page.getByText('Finance operator',{exact:true})).toBeVisible()
 expect((await page.request.get('/portal-api/access/admin')).status()).toBe(403)
 await page.getByRole('button',{name:'Sign out'}).click()
 await expect(page).toHaveURL(root+'/en/login')
 await login(page,'b',true,'en')
 await expect(page.getByRole('link',{name:'Operations center'})).toBeVisible()
 if(process.env.DDA_U02_SCREENSHOTS){await page.setViewportSize({width:360,height:900});await page.screenshot({path:process.env.DDA_U02_SCREENSHOTS+'/u02-admin-mobile.png',fullPage:true})}
 expect((await page.request.get('/portal-api/access/client')).status()).toBe(403)
 await page.getByRole('link',{name:'Operations center'}).click()
 await expect(page.getByText('Authorized access',{exact:true})).toBeVisible()
 sql("UPDATE identity.membership SET active=false WHERE tenant_id='b' AND subject='fb'")
 expect((await page.request.get('/portal-api/session')).status()).toBe(401)
 await page.reload();await expect(page).toHaveURL(root+'/en/login')
 sql("UPDATE identity.membership SET active=true WHERE tenant_id='b' AND subject='fb'")
})
test('rejects unauthorized organization, hostile Origin and unbound callback',async({page})=>{
 await page.goto('/es/login')
 if(process.env.DDA_U02_SCREENSHOTS)await page.screenshot({path:process.env.DDA_U02_SCREENSHOTS+'/u02-login-desktop.png',fullPage:true})
 await page.getByLabel('Organización',{exact:true}).fill('no-such-organization')
 await page.getByRole('button',{name:'Continuar con OIDC'}).click()
 await expect(page.getByRole('alert')).toContainText('No se pudo autorizar')
 expect((await page.request.post('/portal-api/login',{headers:{Origin:'http://127.0.0.1:9999'},data:{tenant:'a',locale:'es'}})).status()).toBe(403)
 expect((await page.request.post('/portal-api/logout',{headers:{Origin:'http://127.0.0.1:9999'},data:{}})).status()).toBe(403)
 expect((await page.request.get('http://127.0.0.1:55487/callback?code=wrong&state=wrong')).status()).toBe(403)
})
test('actual session expiry fails closed',async({page})=>{
 await login(page,'a')
 sql("UPDATE identity.auth_session s SET issued_at=clock_timestamp()-interval '2 minutes',expires_at=clock_timestamp()-interval '1 minute',mfa_verified_at=NULL FROM identity.web_session w WHERE w.session_id=s.session_id AND s.tenant_id='a' AND s.revoked_at IS NULL")
 expect((await page.request.get('/portal-api/session')).status()).toBe(401)
 await page.reload();await expect(page).toHaveURL(root+'/es/login')
})

test('wrong password rejected by real issuer',async({page})=>{
 await page.goto('/en/login')
 await page.getByLabel('Organization',{exact:true}).fill('a')
 await page.getByRole('button',{name:'Continue with OIDC'}).click()
 await page.locator('input[name=password]').fill('invalid-synthetic-password')
 await page.getByRole('button',{name:'Continue',exact:true}).click()
 await expect(page.getByRole('heading',{name:'Access denied'})).toBeVisible()
 expect((await page.request.get(root+'/portal-api/session')).status()).toBe(401)
})
test('database outage fails closed with authenticated browser',async({page})=>{
 const data=process.env.DDA_U02_DATA
 if(!data||!/^\/.+\/target\/pg-frontend-u02\.[A-Za-z0-9]+\/data$/.test(data))throw new Error('isolated lab required')
 await login(page,'a')
 execFileSync('/usr/lib/postgresql/18/bin/pg_ctl',['-D',data,'-m','fast','-w','stop'],{stdio:'ignore'})
 expect((await page.request.get('/portal-api/session')).status()).toBe(503)
 const anonymous=await request.newContext({baseURL:root})
 try{expect((await anonymous.post('/portal-api/login',{headers:{Origin:root},data:{tenant:'a',locale:'es'}})).status()).toBe(503)}finally{await anonymous.dispose()}
 await page.reload()
 await expect(page.getByRole('alert')).toContainText('El servicio de identidad no está disponible')
 await expect(page.getByText('Operador cliente',{exact:true})).toHaveCount(0)
})
test('wrong callback state consumes the attempt and cannot replay',async({page})=>{
 await page.goto('/en/login')
 const started=await page.request.post('/portal-api/login',{headers:{Origin:root},data:{tenant:'a',locale:'en'}})
 expect(started.status()).toBe(200)
 const authorization=await started.json()
 const expected=new URL(authorization.authorization_url).searchParams.get('state')
 expect(Boolean(expected&&expected.length===43)).toBe(true)
 const wrong='x'.repeat(43)
 const callback='http://127.0.0.1:55487/callback?code=synthetic-invalid-code&state='+wrong
 const rejected=await page.request.get(callback,{maxRedirects:0})
 expect(rejected.status()).toBe(303)
 expect(rejected.headers().location).toBe(root+'/en/login?failed=1')
 expect((await page.request.get(callback,{maxRedirects:0})).status()).toBe(403)
 expect((await page.request.get('/portal-api/session')).status()).toBe(401)
})

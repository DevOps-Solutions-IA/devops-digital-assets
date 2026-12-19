import {test,expect} from '@playwright/test'
import type {Page} from '@playwright/test'
import {createPrivateKey,sign} from 'node:crypto'
import {execFileSync} from 'node:child_process'
const password=process.env.DDA_PASSWORD
const second=process.env.DDA_SECOND
const apPassword=process.env.DDA_U03B_APPROVER_PASSWORD
const apSecond=process.env.DDA_U03B_APPROVER_SECOND
if(!password||!second||!apPassword||!apSecond)throw new Error('isolated synthetic identity fixture required')
const root='http://127.0.0.1:55502'
async function login(page:Page,tenant:string,elevated=false,locale:'es'|'en'='es',approver=false){
 await page.goto('/'+locale+'/login')
 await page.getByLabel(locale==='es'?'Organización':'Organization',{exact:true}).fill(tenant)
 await page.getByRole('button',{name:locale==='es'?'Continuar con OIDC':'Continue with OIDC'}).click()
 await expect(page).toHaveURL(/^http:\/\/127\.0\.0\.1:55486\/interaction\//)
 await page.locator('input[name=password]').fill(approver?apPassword!:password!)
 if(elevated){
  await page.locator('summary').click()
  const challenge=await page.locator('code').innerText()
  if(!/^[0-9a-f]{64}$/.test(challenge))throw new Error('invalid fixture challenge')
  const key=createPrivateKey({format:'der',type:'pkcs8',key:Buffer.from('302e020100300506032b657004220420'+ (approver?apSecond:second),'hex')})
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


test('actual OIDC operator quote, distinct approver, exact terms and bilingual UI',async({page})=>{
 await login(page,'a',true,'es')
 await page.getByRole('link',{name:'Portal de cliente'}).click()
 await page.getByRole('combobox',{name:'Referencia de cumplimiento',exact:true}).selectOption('order-case')
 await page.getByRole('combobox',{name:'Wallet de destino',exact:true}).selectOption('lab-wallet')
 await page.getByLabel('Importe principal (sin separadores de miles)',{exact:true}).fill('1000000,00')
 // Focus revalidates session and remounts protected views. Draft stays only in
 // the authenticated workspace memory, no amounts or wallet refs in storage.
 const checked=page.waitForResponse(r=>r.url().endsWith('/portal-api/access/client')&&r.status()===200)
 await page.evaluate(()=>window.dispatchEvent(new Event('focus')))
 await checked
 await expect(page.getByRole('combobox',{name:'Referencia de cumplimiento',exact:true})).toHaveValue('order-case')
 await expect(page.getByRole('combobox',{name:'Wallet de destino',exact:true})).toHaveValue('lab-wallet')
 await expect(page.getByLabel('Importe principal (sin separadores de miles)',{exact:true})).toHaveValue('1000000,00')

 const response=page.waitForResponse(r=>r.url().endsWith('/portal-api/client/quotes')&&r.request().method()==='POST')
 await page.getByRole('button',{name:'Solicitar cotización',exact:true}).click()
 const result=await response;expect(result.status()).toBe(201)
 const q=await result.json();expect(q.principal.minor_units).toBe('100000000')
 expect(q.delivery.network).toBe('TRON');expect(q.wallet_ref).toBe('lab-wallet')
 expect(q.principal).toEqual({asset:'USD',minor_units:'100000000',network:'FIAT',scale:2})
 const detail=page.getByRole('article',{name:'Consultar '+q.quote_id})
 await expect(detail).toBeVisible()
 await expect(detail.getByText('1.000.000,00 USD',{exact:true})).toBeVisible()
 await page.getByRole('button',{name:'Aceptar cotización',exact:true}).click()
 await expect(page.getByRole('dialog')).toContainText('lab-wallet')
 await page.getByRole('button',{name:'Confirmar',exact:true}).click()
 await expect(page.getByText('Cotización aceptada. Requiere aprobación separada.')).toBeVisible()
 await page.getByRole('button',{name:'Cerrar sesión',exact:true}).click()
 await expect(page).toHaveURL(root+'/es/login')
 await login(page,'a',true,'en',true)
 await expect(page.getByText('Client approver',{exact:true})).toBeVisible()
 await page.getByRole('link',{name:'Client portal'}).click()
 await page.getByRole('button',{name:'View quote '+q.quote_id,exact:true}).click()
 const apDetail=page.getByRole('article',{name:'View quote '+q.quote_id})
 await expect(apDetail.getByText('1,000,000.00 USD',{exact:true})).toBeVisible()
 await expect(apDetail.getByText('Accepted',{exact:true})).toBeVisible()
 await page.getByRole('button',{name:'Approve quote',exact:true}).click()
 await expect(page.getByRole('dialog')).toContainText('TRON')
 await page.getByRole('button',{name:'Confirm',exact:true}).click()
 await expect(page.getByText(/Order approved; awaiting wallet and funding:/)).toBeVisible()
 await page.getByRole('button',{name:'Refresh',exact:true}).click()
 await expect(page.getByTestId('portal-order-count')).toHaveText('3')
 await expect(page.getByText('Quote: '+q.quote_id,{exact:true})).toBeVisible()
 if(!/^[a-f0-9-]{36}$/.test(q.quote_id))throw new Error('unexpected quote id')
 const actual=execFileSync('/usr/lib/postgresql/18/bin/psql',['-X','-qAt','-v','ON_ERROR_STOP=1','-c',"SELECT c.initiator||':'||o.approver||':'||o.state||':'||(SELECT count(*) FROM orders.order_outbox e WHERE e.tenant_id=o.tenant_id AND e.order_id=o.order_id)::text||':'||(SELECT count(*) FROM settlement.funding f WHERE f.tenant_id=o.tenant_id AND f.order_id=o.order_id)::text FROM orders.approved_order o JOIN orders.client_acceptance c USING(tenant_id,quote_id) WHERE o.tenant_id='a' AND o.quote_id='"+q.quote_id+"'"],{encoding:'utf8'}).trim()
 expect(actual).toBe('op:ap:AWAITING_WALLET_AND_FUNDING:1:0')
 await page.setViewportSize({width:360,height:900})
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
 if(process.env.DDA_U03_SCREENSHOTS)await page.screenshot({path:process.env.DDA_U03_SCREENSHOTS+'/u03b-approver-mobile.png',fullPage:true})
})
test('no MFA does not expose mutation controls; foreign Origin rejected; viewer and revoked cookies denied',async({page})=>{
 await login(page,'a',false,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 await expect(page.getByText('Current MFA is required to request, accept or approve.')).toBeVisible()
 await expect(page.getByRole('button',{name:'Request quote',exact:true})).toHaveCount(0)
 const req={principal:{asset:'USD',minor_units:'100000'},target_asset:'USDT_TRON',case_ref:'order-case',wallet_ref:'lab-wallet'}
 expect((await page.request.post('/portal-api/client/quotes',{headers:{Origin:root,'Idempotency-Key':'browser-no-mfa'},data:req})).status()).toBe(403)
 expect((await page.request.post('/portal-api/client/quotes',{headers:{Origin:'http://127.0.0.1:9999','Idempotency-Key':'browser-foreign'},data:req})).status()).toBe(403)
 const cookie=(await page.context().cookies()).find(c=>c.name==='dda_web')!
 await page.getByRole('button',{name:'Sign out'}).click()
 await expect(page).toHaveURL(root+'/en/login')
 expect((await page.request.get('/portal-api/client/quotes?before=&limit=5',{headers:{Cookie:'dda_web='+cookie.value}})).status()).toBe(401)
 await login(page,'d',false,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 await expect(page.getByRole('heading',{name:'Quotes',exact:true})).toHaveCount(0)
 expect((await page.request.get('/portal-api/client/quotes?before=&limit=5')).status()).toBe(403)
})
test('alternate laboratory account rejects the primary account possession proof',async({page})=>{
 await page.goto('/en/login')
 await page.getByLabel('Organization',{exact:true}).fill('a')
 await page.getByRole('button',{name:'Continue with OIDC'}).click()
 await expect(page).toHaveURL(/^http:\/\/127\.0\.0\.1:55486\/interaction\//)
 await page.locator('input[name=password]').fill(apPassword!)
 await page.locator('summary').click()
 const challenge=await page.locator('code').innerText()
 const key=createPrivateKey({format:'der',type:'pkcs8',key:Buffer.from('302e020100300506032b657004220420'+second,'hex')})
 await page.locator('input[name=proof]').fill(sign(null,Buffer.from('DDA_LAB_LOGIN_V1:'+challenge),key).toString('base64'))
 await page.getByRole('button',{name:'Continue',exact:true}).click()
 await expect(page.getByRole('heading',{name:'Access denied'})).toBeVisible()
 expect((await page.request.get(root+'/portal-api/session')).status()).toBe(401)
})
test('actual quote database outage hides rows and rejects reads and writes',async({page})=>{
 const path=process.env.DDA_U03_DATA
 if(!path||!/^\/home\/wundah\/devops-digital-assets\/target\/pg-portal-u03b\.[A-Za-z0-9]+\/data$/.test(path))throw new Error('isolated quote lab required')
 await login(page,'a',true,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 await expect(page.getByRole('heading',{name:'Organization quotes'})).toBeVisible()
 await page.getByRole('combobox',{name:'Compliance reference',exact:true}).selectOption('order-case')
 await page.getByRole('combobox',{name:'Destination wallet',exact:true}).selectOption('lab-wallet')
 await page.getByRole('textbox',{name:'Principal amount (no thousands separators)',exact:true}).fill('1000.00')
 execFileSync('/usr/lib/postgresql/18/bin/pg_ctl',['-D',path,'-m','fast','-w','stop'],{stdio:'ignore'})
 expect((await page.request.get('/portal-api/client/quotes?before=&limit=5')).status()).toBe(503)
 expect((await page.request.get('/portal-api/session')).status()).toBe(503)
 const req={principal:{asset:'USD',minor_units:'100000'},target_asset:'USDT_TRON',case_ref:'order-case',wallet_ref:'lab-wallet'}
 expect((await page.request.post('/portal-api/client/quotes',{headers:{Origin:root,'Idempotency-Key':'outage'},data:req})).status()).toBe(503)
 await page.getByRole('button',{name:'Request quote',exact:true}).click()
 await expect(page.getByText(/Service unavailable; check status before retrying/)).toBeVisible()
 await expect(page.getByRole('button',{name:'Request quote',exact:true})).toHaveCount(0)
 await expect(page.getByRole('heading',{name:'Organization quotes'})).toHaveCount(0)
 await page.getByRole('button',{name:'Refresh',exact:true}).click()
 await expect(page.getByTestId('portal-order-count')).toHaveCount(0)
})

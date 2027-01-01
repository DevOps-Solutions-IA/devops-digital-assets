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
  const key=createPrivateKey({format:'der',type:'pkcs8',key:Buffer.from('302e020100300506032b657004220420'+(approver?apSecond:second),'hex')})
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

test('operator dashboard, quotes, wallets and native control on one laboratory',async({page})=>{
 await login(page,'a',true,'es')
 await page.getByRole('link',{name:'Portal de cliente'}).click()
 await expect(page.getByRole('heading',{name:'Resumen de actividad'})).toBeVisible()
 await expect(page.getByRole('heading',{name:'Cotizaciones'})).toBeVisible()
 await expect(page.getByRole('heading',{name:'Wallets',exact:true})).toBeVisible()
 await expect(page.getByRole('heading',{name:'Wallets nativas'})).toBeVisible()
 await expect(page.getByText('Los documentos requieren rol aprobador y MFA vigente.')).toBeVisible()
 await page.getByRole('combobox',{name:'Referencia de cumplimiento',exact:true}).selectOption('order-case')
 await page.getByRole('combobox',{name:'Wallet de destino',exact:true}).selectOption('u03e-wallet')
 await page.getByLabel('Importe principal (sin separadores de miles)',{exact:true}).fill('10000,00')
 const created=page.waitForResponse(r=>r.url().endsWith('/portal-api/client/quotes')&&r.request().method()==='POST')
 await page.getByRole('button',{name:'Solicitar cotización',exact:true}).click()
 const result=await created
 expect(result.status()).toBe(201)
 const quote=await result.json()
 await page.getByRole('button',{name:'Aceptar cotización',exact:true}).click()
 await page.getByRole('button',{name:'Confirmar',exact:true}).click()
 await expect(page.getByText('Cotización aceptada. Requiere aprobación separada.')).toBeVisible()
 await page.getByRole('button',{name:'Cerrar sesión',exact:true}).click()
 await expect(page).toHaveURL(root+'/es/login')
 await login(page,'a',true,'en',true)
 await page.getByRole('link',{name:'Client portal'}).click()
 await page.getByRole('button',{name:'View quote '+quote.quote_id,exact:true}).click()
 await page.getByRole('button',{name:'Approve quote',exact:true}).click()
 await page.getByRole('button',{name:'Confirm',exact:true}).click()
 await expect(page.getByText(/Order approved; awaiting wallet and funding:/)).toBeVisible()
 await page.getByRole('button',{name:'Refresh',exact:true}).click()
 const order=page.getByRole('article').filter({hasText:'Quote: '+quote.quote_id})
 await order.getByRole('button',{name:'Funding instructions (laboratory)',exact:true}).click()
 await expect(order.getByText('Do not transfer funds. No production bank instructions are available.')).toBeVisible()
 await expect(page.getByRole('heading',{name:'Laboratory documents'})).toBeVisible()
 await expect(page.getByText('Laboratory invoice')).toBeVisible()
 const overview=page.getByRole('region',{name:'Activity overview'})
 if(await overview.getByRole('article').filter({hasText:'Compensated (laboratory)'}).count()===0){
  await overview.getByRole('button',{name:'Next',exact:true}).click()
 }
 await overview.getByRole('article').filter({hasText:'Compensated (laboratory)'}).getByRole('button',{name:'History and reconciliation'}).click()
 await expect(page.getByText('Compensation recorded.')).toBeVisible()
 await page.getByRole('button',{name:'ES',exact:true}).click()
 await expect(page.getByRole('heading',{name:'Resumen de actividad'})).toBeVisible()
 await page.setViewportSize({width:360,height:900})
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
})

test('document history pagination, tenant isolation and MFA denial',async({page})=>{
 await login(page,'a',false,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 expect((await page.request.get('/portal-api/client/documents?before=&limit=1')).status()).toBe(403)
 await page.getByRole('button',{name:'Sign out'}).click()
 await expect(page).toHaveURL(root+'/en/login')
 await login(page,'a',true,'en',true)
 await page.getByRole('link',{name:'Client portal'}).click()
 const first=await (await page.request.get('/portal-api/client/documents?before=&limit=1')).json()
 expect(first.items).toHaveLength(1)
 expect(first.next_before).toBeTruthy()
 const secondPage=await (await page.request.get('/portal-api/client/documents?before='+encodeURIComponent(first.next_before)+'&limit=1')).json()
 expect(secondPage.items).toHaveLength(1)
 expect(secondPage.items[0].digest).not.toBe(first.items[0].digest)
 const listed=await (await page.request.get('/portal-api/client/documents?before=&limit=5')).json()
 const order=listed.items[0].order_id as string
 await page.getByRole('button',{name:'Sign out'}).click()
 await login(page,'b',true,'en')
 await expect(page.getByRole('link',{name:'Client portal'})).toHaveCount(0)
 expect((await page.request.get('/portal-api/client/overview')).status()).toBe(403)
 expect((await page.request.get('/portal-api/client/documents?before=&limit=5')).status()).toBe(403)
 expect((await page.request.get('/portal-api/client/documents/'+order+'/INVOICE_LAB')).status()).toBe(403)
})

test('actual database outage hides previous portal values',async({page})=>{
 const path=process.env.DDA_U03E_DATA
 if(!path||!/^\/.+\/target\/pg-portal-u03e\.[A-Za-z0-9]+\/data$/.test(path))throw new Error('isolated U03E laboratory required')
 await login(page,'a',false,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 await expect(page.getByTestId('portal-order-count')).not.toHaveText('')
 execFileSync('/usr/lib/postgresql/18/bin/pg_ctl',['-D',path,'-m','fast','-w','stop'],{stdio:'ignore'})
 expect((await page.request.get('/portal-api/client/overview')).status()).toBe(503)
 await page.getByRole('button',{name:'Refresh',exact:true}).click()
 await expect(page.getByRole('region',{name:'Activity overview'}).getByRole('alert')).toContainText('Previous data was hidden')
 await expect(page.getByTestId('portal-order-count')).toHaveCount(0)
})

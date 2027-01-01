import {test,expect} from '@playwright/test'
import type {Page} from '@playwright/test'
import {createPrivateKey,sign} from 'node:crypto'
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
test('MFA approver sees authentic reconciled invoice without private fiscal fields',async({page})=>{
 await login(page,'a',true,'es',true)
 await page.getByRole('link',{name:'Portal de cliente'}).click()
 await expect(page.getByRole('heading',{name:'Documentos de laboratorio'})).toBeVisible()
 await expect(page.getByText('Factura de laboratorio')).toBeVisible()
 await expect(page.getByText('Nota de crédito de laboratorio')).toBeVisible()
 await expect(page.getByText('1.000.000,00 USD',{exact:true}).first()).toBeVisible()
 await expect(page.getByText('21.000,00 USD',{exact:true}).first()).toBeVisible()
 await expect(page.getByText('3990,00 USD',{exact:true}).first()).toBeVisible()
 const listed=await (await page.request.get('/portal-api/client/documents?before=&limit=5')).json()
 expect(listed.items.length).toBeGreaterThanOrEqual(2)
 const invoice=listed.items.find((x:{kind:string})=>x.kind==='INVOICE_LAB')
 expect(invoice.principal).toEqual({asset:'USD',minor_units:'100000000',scale:2,network:'FIAT'})
 expect(JSON.stringify(listed)).not.toMatch(/estimated_own_cost|income_tax|"net"|"route"|journal/)
 const detail=await (await page.request.get('/portal-api/client/documents/'+invoice.order_id+'/INVOICE_LAB')).json()
 expect(detail.legal_invoice).toBe(false)
 expect(detail.iva.minor_units).toBe('399000')
 expect(JSON.stringify(detail)).not.toMatch(/estimated_own_cost|income_tax|"ica"|"gmf"/)
 await page.getByRole('button',{name:'Ver documento autorizado'}).first().click()
 await expect(page.getByRole('article',{name:'Ver documento autorizado'})).toBeVisible()
 await page.getByRole('article',{name:'Orden '+invoice.order_id}).getByRole('button',{name:'Historial y conciliación'}).click()
 await expect(page.getByText('Compensación registrada.')).toBeVisible()
 await page.getByRole('button',{name:'EN',exact:true}).click()
 await expect(page.getByRole('heading',{name:'Laboratory documents'})).toBeVisible()
 await page.setViewportSize({width:360,height:900})
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
})
test('operator cannot read documents and other tenant cannot download',async({page})=>{
 await login(page,'a',false,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 await expect(page.getByText('Documents require the approver role and current MFA.')).toBeVisible()
 expect((await page.request.get('/portal-api/client/documents?before=&limit=5')).status()).toBe(403)
 await page.getByRole('button',{name:'Sign out'}).click()
 await expect(page).toHaveURL(root+'/en/login')
 await login(page,'a',true,'en',true)
 await page.getByRole('link',{name:'Client portal'}).click()
 const listed=await (await page.request.get('/portal-api/client/documents?before=&limit=5')).json()
 const order=listed.items[0].order_id as string
 await page.getByRole('button',{name:'Sign out'}).click()
 await expect(page).toHaveURL(root+'/en/login')
 await login(page,'c',true,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 const other=await (await page.request.get('/portal-api/client/documents?before=&limit=5')).json()
 expect(other.items).toEqual([])
 expect((await page.request.get('/portal-api/client/documents/'+order+'/INVOICE_LAB')).status()).toBe(404)
})

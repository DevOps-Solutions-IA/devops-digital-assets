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


test('actual PostgreSQL outage denies wallet reads and proof issuance',async({page})=>{
 const db=process.env.DDA_U03C_DATA
 if(!db||!/^\/home\/wundah\/devops-digital-assets\/target\/pg-portal-u03c\.[A-Za-z0-9]+\/data$/.test(db))throw new Error('isolated U03C laboratory required')
 await login(page,'a',true,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 await expect(page.getByRole('article',{name:'lab-wallet',exact:true})).toBeVisible()
 execFileSync('/usr/lib/postgresql/18/bin/pg_ctl',['-D',db,'-m','fast','-w','stop'],{stdio:'ignore'})
 expect((await page.request.get('/portal-api/client/wallets?after=&limit=10')).status()).toBe(503)
 expect((await page.request.post('/portal-api/client/wallets/lab-wallet/challenge',{data:{},headers:{Origin:root}})).status()).toBe(503)
 await page.getByRole('button',{name:'Refresh wallets',exact:true}).click()
 await expect(page.getByRole('article',{name:'lab-wallet',exact:true})).toHaveCount(0)
})

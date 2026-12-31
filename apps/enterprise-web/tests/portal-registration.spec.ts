import {test,expect} from '@playwright/test'
import type {Page} from '@playwright/test'
import {createPrivateKey,sign,generateKeyPairSync} from 'node:crypto'
const password=process.env.DDA_PASSWORD
const second=process.env.DDA_SECOND
const apPassword=process.env.DDA_U03C_REVIEWER_PASSWORD
const apSecond=process.env.DDA_U03C_REVIEWER_SECOND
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
async function quoteOptions(page:Page){
 // institutional.authorize admits 30 requests per tenant+subject per UTC minute.
 let body:unknown
 await expect.poll(async()=>{
  const r=await page.request.get('/portal-api/client/quote-options')
  if(r.status()===429)return 429
  expect(r.status()).toBe(200)
  body=await r.json()
  return 200
 },{timeout:70000}).toBe(200)
 return body as {wallets:{wallet_ref:string}[]}
}


test('actual OIDC separate operator and reviewer admit externally signed laboratory wallet',async({page})=>{
 const k=generateKeyPairSync('ed25519'),pub=k.publicKey.export({type:'spki',format:'der'}).subarray(-32).toString('hex')
 await login(page,'a',true,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 const panel=page.getByRole('region',{name:'Wallet registration',exact:true})
 await panel.getByLabel('Wallet reference',{exact:true}).fill('browser-registration')
 await panel.getByLabel('Compliance case',{exact:true}).fill('order-case')
 await panel.getByLabel('Ed25519 public key (64 hex characters; never private)',{exact:true}).fill(pub)
 await panel.getByRole('button',{name:'Request registration',exact:true}).click()
 const row=panel.getByRole('article',{name:'Registration browser-registration',exact:true})
 await expect(row.getByText('Pending proof',{exact:true})).toBeVisible()
 await row.getByRole('button',{name:'Get registration challenge'}).click()
 const msg=await row.getByTestId('registration-message').innerText()
 expect(msg).toContain('DDA_LAB_NEW_WALLET_V1:a:browser-registration:USDT_TRON:order-case:')
 await row.getByLabel('Registration signature (unpadded base64url)').fill(sign(null,Buffer.from(msg),k.privateKey).toString('base64url'))
 await row.getByRole('button',{name:'Verify registration proof'}).click()
 await expect(row.getByText('Pending review',{exact:true})).toBeVisible()
 expect((await quoteOptions(page)).wallets.some(w=>w.wallet_ref==='browser-registration')).toBe(false)
 await page.getByRole('button',{name:'Sign out',exact:true}).click()
 await expect(page).toHaveURL(root+'/en/login')
 await login(page,'a',true,'en',true)
 await page.getByRole('link',{name:'Operations center'}).click()
 const review=page.getByRole('region',{name:'Wallet review',exact:true})
 const proposal=review.getByRole('article',{name:'Registration browser-registration',exact:true})
 await expect(proposal.getByText('Pending review',{exact:true})).toBeVisible()
 await proposal.getByRole('button',{name:'Admit laboratory wallet'}).click()
 await page.getByRole('dialog').getByRole('button',{name:'Admit laboratory wallet'}).click()
 await expect(proposal.getByText('Admitted in laboratory',{exact:true})).toBeVisible()
 await page.setViewportSize({width:360,height:900})
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
 await page.getByRole('button',{name:'Sign out',exact:true}).click()
 await expect(page).toHaveURL(root+'/en/login')
 await login(page,'a',true,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 await expect(page.getByRole('region',{name:'Wallets',exact:true}).getByRole('article',{name:'browser-registration',exact:true}).getByText('Laboratory key verified')).toBeVisible()
 expect((await quoteOptions(page)).wallets.some(w=>w.wallet_ref==='browser-registration')).toBe(true)
})

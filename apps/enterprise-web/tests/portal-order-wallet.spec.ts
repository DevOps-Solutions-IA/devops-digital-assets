import {test,expect} from '@playwright/test'
import type {Page} from '@playwright/test'
import {createPrivateKey,sign,generateKeyPairSync} from 'node:crypto'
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


test('actual OIDC approved order signs canonical bytes and observes persisted proof without transfer',async({page})=>{
 const k=generateKeyPairSync('ed25519')
 const publicHex=k.publicKey.export({type:'spki',format:'der'}).subarray(-32).toString('hex')
 if(!/^[0-9a-f]{64}$/.test(publicHex))throw new Error('invalid synthetic key')
 execFileSync('/usr/lib/postgresql/18/bin/psql',['-X','-qAt','-v','ON_ERROR_STOP=1','-c',"INSERT INTO settlement.wallet VALUES ('a','browser-order-wallet','USDT_TRON',decode('"+publicHex+"','hex'))"])
 await login(page,'a',true,'es')
 await page.getByRole('link',{name:'Portal de cliente'}).click()
 const quote=await page.request.post('/portal-api/client/quotes',{headers:{Origin:root,'Idempotency-Key':'browser-order-wallet-quote'},data:{principal:{asset:'USD',minor_units:'100000000'},target_asset:'USDT_TRON',case_ref:'order-case',wallet_ref:'browser-order-wallet'}})
 expect(quote.status()).toBe(201);const q=await quote.json()
 expect((await page.request.post('/portal-api/client/quotes/'+q.quote_id+'/accept',{headers:{Origin:root},data:{terms_hash:q.terms_hash}})).status()).toBe(200)
 await page.getByRole('button',{name:'Cerrar sesión',exact:true}).click()
 await expect(page).toHaveURL(root+'/es/login')
 await login(page,'a',true,'en',true)
 const approved=await page.request.post('/portal-api/client/quotes/'+q.quote_id+'/approve',{headers:{Origin:root,'Idempotency-Key':'browser-order-wallet-approval'},data:{terms_hash:q.terms_hash}})
 expect(approved.status()).toBe(201);const {order_id}=await approved.json()
 await page.getByRole('link',{name:'Client portal'}).click()
 const order=page.getByRole('article',{name:'Order '+order_id,exact:true})
 await order.getByRole('button',{name:'Funding instructions (laboratory)',exact:true}).click()
 await order.getByRole('button',{name:'Authorize wallet for this order',exact:true}).click()
 const wire=Buffer.from(await order.getByTestId('order-signing-bytes').innerText(),'base64url')
 expect(wire.subarray(0,23).toString()).toContain('DDA_LAB_ORDER_PROOF_V1')
 await order.getByRole('textbox',{name:'Ed25519 signature (unpadded base64url)'}).fill(sign(null,wire,k.privateKey).toString('base64url'))
 await order.getByRole('button',{name:'Verify signature',exact:true}).click()
 await expect(order.getByText('Order proof recorded. No funds moved.')).toBeVisible()
 await expect(order.getByText('Current cryptographic order proof (does not allow transfers)',{exact:true})).toBeVisible()
 expect((await page.request.get('/portal-api/client/orders/'+order_id+'/funding')).status()).toBe(200)
 await page.setViewportSize({width:360,height:900})
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
})

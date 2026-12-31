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


test('actual OIDC and external lab signer verify ownership, distinct approver revokes and reads funding',async({page})=>{
 const k=generateKeyPairSync('ed25519')
 const publicHex=k.publicKey.export({type:'spki',format:'der'}).subarray(-32).toString('hex')
 if(!/^[0-9a-f]{64}$/.test(publicHex))throw new Error('invalid synthetic key')
 execFileSync('/usr/lib/postgresql/18/bin/psql',['-X','-qAt','-v','ON_ERROR_STOP=1','-c',"INSERT INTO settlement.wallet VALUES ('a','browser-wallet','USDT_TRON',decode('"+publicHex+"','hex'))"])
 await login(page,'a',true,'es')
 await page.getByRole('link',{name:'Portal de cliente'}).click()
 const wallet=page.getByRole('article',{name:'browser-wallet',exact:true})
 await expect(wallet).toBeVisible()
 await wallet.getByRole('button',{name:'Verificar titularidad de clave'}).click()
 const message=await wallet.locator('code').innerText()
 expect(message).toContain(':USDT_TRON:')
 await wallet.getByRole('textbox',{name:'Firma Ed25519 (base64url sin relleno)'}).fill(sign(null,Buffer.from(message),k.privateKey).toString('base64url'))
 await wallet.getByRole('button',{name:'Validar firma',exact:true}).click()
 await expect(wallet.getByText('Clave de laboratorio verificada',{exact:true})).toBeVisible()
 await expect(wallet.getByRole('button',{name:'Revocar',exact:true})).toHaveCount(0)
 await page.getByRole('button',{name:'Cerrar sesión',exact:true}).click()
 await expect(page).toHaveURL(root+'/es/login')
 await login(page,'a',true,'en',true)
 await page.getByRole('link',{name:'Client portal'}).click()
 await wallet.getByRole('button',{name:'Revoke',exact:true}).click()
 await page.getByRole('dialog').getByRole('button',{name:'Revoke',exact:true}).click()
 await expect(wallet.getByText('Revoked',{exact:true})).toBeVisible()
 const order=page.getByRole('article').filter({hasText:'Quote: portal-a-1'})
 await order.getByRole('button',{name:'Funding instructions (laboratory)',exact:true}).click()
 await expect(order.getByText('Do not transfer funds. No production bank instructions are available.')).toBeVisible()
 await expect(order.getByText('u03c-synthetic-reference',{exact:true})).toBeVisible()
 await expect(order.getByText('No current order authorization',{exact:true})).toBeVisible()
 await page.setViewportSize({width:360,height:900})
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
})
test('operator without MFA cannot request challenge and external bank data is not admitted',async({page})=>{
 await login(page,'a',false,'en')
 await page.getByRole('link',{name:'Client portal'}).click()
 await expect(page.getByRole('heading',{name:'Wallets',exact:true})).toBeVisible()
 await expect(page.getByRole('button',{name:'Verify key ownership',exact:true})).toHaveCount(0)
 expect((await page.request.post('/portal-api/client/wallets/lab-wallet/challenge',{headers:{Origin:root},data:{}})).status()).toBe(403)
 expect((await page.request.post('/portal-api/client/wallets/lab-wallet/challenge',{headers:{Origin:root},data:{private_key:'synthetic-not-a-key'}})).status()).toBe(400)
})

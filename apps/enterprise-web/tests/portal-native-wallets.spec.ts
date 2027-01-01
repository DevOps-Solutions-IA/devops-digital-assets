import {test,expect} from '@playwright/test'
import type {Page} from '@playwright/test'
import {createPrivateKey,sign} from 'node:crypto'
import {execFileSync,spawn} from 'node:child_process'
import {mkdtempSync,writeFileSync,rmSync,statSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
const password=process.env.DDA_PASSWORD
const second=process.env.DDA_SECOND
const apPassword=process.env.DDA_U03C_REVIEWER_PASSWORD
const apSecond=process.env.DDA_U03C_REVIEWER_SECOND
if(!password||!second||!apPassword||!apSecond)throw new Error('isolated synthetic identity fixture required')
const root='http://127.0.0.1:55502'
const cast='/home/wundah/.foundry/bin/cast'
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
function foundry(dir:string,args:string[],password:string){
 return execFileSync(cast,args,{encoding:'utf8',env:{...process.env,CAST_PASSWORD:password},timeout:45000}).trim()
}

test('actual OIDC operator and reviewer admit independently signed native EVM control',async({page})=>{
 const dir=mkdtempSync(join(tmpdir(),'dda-native-ui-'))
 const pw=join(dir,'pw'), secret='native-ui-'+Date.now()
 writeFileSync(pw,secret)
 try{
  foundry(dir,['wallet','new',dir,'dda-native-ui'],secret)
  const key=join(dir,'dda-native-ui')
  const address=foundry(dir,['wallet','address','--keystore',key,'--password-file',pw],secret).toLowerCase()
  await login(page,'a',true,'en')
  await page.getByRole('link',{name:'Client portal'}).click()
  const panel=page.getByRole('region',{name:'Native wallets',exact:true})
  await panel.getByLabel('Wallet reference',{exact:true}).fill('browser-native')
  await panel.getByLabel('Compliance case',{exact:true}).fill('order-case')
  await panel.getByLabel('Network',{exact:true}).selectOption('eip155:11155111')
  await panel.getByLabel('Account address',{exact:true}).fill(address)
  await panel.getByRole('button',{name:'Request native control',exact:true}).click()
  const row=panel.getByRole('article',{name:'Native browser-native',exact:true})
  await expect(row.getByText('Pending proof',{exact:true})).toBeVisible()
  await row.getByRole('button',{name:'Get native challenge'}).click()
  const msg=await row.getByTestId('native-message').evaluate(el=>el.textContent??'')
  expect(msg.startsWith('DevOps Digital Assets - native wallet control v1\n')).toBe(true)
  expect(msg).toContain(address)
  const signature=foundry(dir,['wallet','sign','--keystore',key,'--password-file',pw,msg],secret)
  await row.getByLabel('Native signature (128/130 hex, or BIP-322 signature)').fill(signature)
  await row.getByRole('button',{name:'Verify native proof'}).click()
  await expect(row.getByText('Pending review',{exact:true})).toBeVisible()
  await page.getByRole('button',{name:'Sign out',exact:true}).click()
  await expect(page).toHaveURL(root+'/en/login')
  await login(page,'a',true,'en',true)
  await page.getByRole('link',{name:'Operations center'}).click()
  const review=page.getByRole('region',{name:'Native wallet review',exact:true})
  const proposal=review.getByRole('article',{name:'Native browser-native',exact:true})
  await expect(proposal.getByText('Pending review',{exact:true})).toBeVisible()
  await proposal.getByRole('button',{name:'Admit native control'}).click()
  await page.getByRole('dialog').getByRole('button',{name:'Admit native control'}).click()
  await expect(proposal.getByText('Admitted in laboratory',{exact:true})).toBeVisible()
  await review.getByRole('button',{name:'Audit historical proofs'}).click()
  await expect(review.getByText('NOT_NATIVE_CHAIN_PROOF')).toBeVisible()
  await page.setViewportSize({width:360,height:900})
  expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
 }finally{rmSync(dir,{recursive:true,force:true})}
})

test('actual OIDC operator submits independently signed Bitcoin testnet BIP-322 control',async({page})=>{
 const helper=['/home/wundah/devops-digital-assets/target/release/examples/bip322_lab','/home/wundah/devops-digital-assets/target/debug/examples/bip322_lab'].find(p=>{try{return statSync(p).isFile()}catch{return false}})
 if(!helper)throw new Error('bip322 laboratory signer missing')
 const signer=spawn(helper,['testnet'],{stdio:['pipe','pipe','pipe']})
 const lines:string[]=[]
 let buf=''
 signer.stdout.setEncoding('utf8')
 signer.stdout.on('data',chunk=>{buf+=chunk;let i;while((i=buf.indexOf('\n'))>=0){lines.push(buf.slice(0,i));buf=buf.slice(i+1)}})
 const nextLine=async()=>{for(let i=0;i<80;i++){if(lines.length)return lines.shift() as string;await new Promise(r=>setTimeout(r,50))}throw new Error('bip322 laboratory signer timeout')}
 try{
  const address=await nextLine()
  expect(address.startsWith('tb1q')).toBe(true)
  await login(page,'a',true,'en')
  await page.getByRole('link',{name:'Client portal'}).click()
  const panel=page.getByRole('region',{name:'Native wallets',exact:true})
  await panel.getByLabel('Wallet reference',{exact:true}).fill('browser-btc')
  await panel.getByLabel('Compliance case',{exact:true}).fill('order-case')
  await panel.getByLabel('Network',{exact:true}).selectOption('bip122:000000000933ea01ad0ee984209779ba')
  await panel.getByLabel('Account address',{exact:true}).fill(address)
  await panel.getByRole('button',{name:'Request native control',exact:true}).click()
  const row=panel.getByRole('article',{name:'Native browser-btc',exact:true})
  await expect(row.getByText('Pending proof',{exact:true})).toBeVisible()
  await row.getByRole('button',{name:'Get native challenge'}).click()
  const msg=await row.getByTestId('native-message').evaluate(el=>el.textContent??'')
  expect(msg.startsWith('DevOps Digital Assets - native wallet control v1\n')).toBe(true)
  expect(msg).toContain(address)
  signer.stdin.write(msg)
  signer.stdin.end()
  const signature=await nextLine()
  expect(signature.startsWith('smp')).toBe(true)
  await row.getByLabel('Native signature (128/130 hex, or BIP-322 signature)').fill(signature)
  await row.getByRole('button',{name:'Verify native proof'}).click()
  await expect(row.getByText('Pending review',{exact:true})).toBeVisible()
  await page.getByRole('button',{name:'Sign out',exact:true}).click()
  await expect(page).toHaveURL(root+'/en/login')
  await login(page,'a',true,'en',true)
  await page.getByRole('link',{name:'Operations center'}).click()
  const review=page.getByRole('region',{name:'Native wallet review',exact:true})
  const proposal=review.getByRole('article',{name:'Native browser-btc',exact:true})
  await expect(proposal.getByText('Pending review',{exact:true})).toBeVisible()
  await proposal.getByRole('button',{name:'Admit native control'}).click()
  await page.getByRole('dialog').getByRole('button',{name:'Admit native control'}).click()
  await expect(proposal.getByText('Admitted in laboratory',{exact:true})).toBeVisible()
  await page.setViewportSize({width:360,height:900})
  expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
 }finally{
  signer.kill()
 }
})

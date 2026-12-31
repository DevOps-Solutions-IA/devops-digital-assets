# Instructions

- Following Playwright test failed.
- Explain why, be concise, respect Playwright best practices.
- Provide a snippet of code with the fix, if possible.

# Test info

- Name: portal-native-wallets.spec.ts >> actual OIDC operator and reviewer admit independently signed native EVM control
- Location: tests/portal-native-wallets.spec.ts:45:1

# Error details

```
Error: expect(received).toBe(expected) // Object.is equality

Expected: true
Received: false
```

# Page snapshot

```yaml
- generic [ref=e3]:
  - banner [ref=e4]:
    - link "DEVOPS Digital Assets" [ref=e5] [cursor=pointer]:
      - /url: /en/workspace
      - img [ref=e7]
      - generic [ref=e11]:
        - strong [ref=e12]: DEVOPS
        - generic [ref=e13]: Digital Assets
    - generic [ref=e14]:
      - group "Language" [ref=e15]:
        - img [ref=e16]
        - button "ES" [ref=e19] [cursor=pointer]
        - button "EN" [pressed] [ref=e20] [cursor=pointer]
      - button "Change theme" [ref=e21] [cursor=pointer]:
        - img [ref=e22]
  - main [ref=e24]:
    - generic [ref=e25]:
      - heading "Client portal" [level=1] [ref=e26]
      - status [ref=e27]:
        - generic [ref=e28]:
          - img [ref=e29]
          - text: Authorized access
      - generic [ref=e32]:
        - generic [ref=e33]:
          - term [ref=e34]: Organization
          - definition [ref=e35]:
            - img [ref=e36]
            - text: a
        - generic [ref=e40]:
          - term [ref=e41]: Role
          - definition [ref=e42]: Client operator
        - generic [ref=e43]:
          - term [ref=e44]: Multifactor verification
          - definition [ref=e45]: Verified
        - generic [ref=e46]:
          - term [ref=e47]: Expires
          - definition [ref=e48]: Dec 31, 2026, 9:21 PM UTC
      - region "Activity overview" [ref=e49]:
        - generic [ref=e50]:
          - generic [ref=e51]:
            - heading "Activity overview" [level=2] [ref=e52]
            - paragraph [ref=e53]: Read only · laboratory
          - button "Refresh" [ref=e54] [cursor=pointer]:
            - img [ref=e55]
            - text: Refresh
        - generic [ref=e60]:
          - generic [ref=e61]: Approved orders
          - strong [ref=e62]: "2"
        - paragraph [ref=e63]: Order details require the approver role and current MFA.
      - region "Wallets" [ref=e64]:
        - generic [ref=e65]:
          - generic [ref=e66]:
            - heading "Wallets" [level=2] [ref=e67]
            - paragraph [ref=e68]: "Laboratory: synthetic Ed25519 keys. These are not blockchain addresses and cannot receive transfers."
          - button "Refresh wallets" [ref=e69] [cursor=pointer]
        - article "lab-wallet" [ref=e70]:
          - generic [ref=e71]:
            - generic [ref=e72]:
              - strong [ref=e73]: lab-wallet
              - paragraph [ref=e74]: USDT · TRON
            - generic [ref=e75]:
              - img [ref=e76]
              - text: Allowlisted
          - button "Verify key ownership" [ref=e79] [cursor=pointer]
        - article "u03c-expired" [ref=e80]:
          - generic [ref=e81]:
            - generic [ref=e82]:
              - strong [ref=e83]: u03c-expired
              - paragraph [ref=e84]: USDT · ETHEREUM
            - generic [ref=e85]:
              - img [ref=e86]
              - text: Revoked
        - article "u03c-verified" [ref=e90]:
          - generic [ref=e91]:
            - generic [ref=e92]:
              - strong [ref=e93]: u03c-verified
              - paragraph [ref=e94]: USDT · TRON
            - generic [ref=e95]:
              - img [ref=e96]
              - text: Revoked
        - article "u03c-weak-legacy" [ref=e100]:
          - generic [ref=e101]:
            - generic [ref=e102]:
              - strong [ref=e103]: u03c-weak-legacy
              - paragraph [ref=e104]: USDT · TRON
            - generic [ref=e105]:
              - img [ref=e106]
              - text: Revoked
      - region "Wallet registration" [ref=e110]:
        - generic [ref=e111]:
          - generic [ref=e112]:
            - heading "Wallet registration" [level=2] [ref=e113]
            - paragraph [ref=e114]: Laboratory only. A synthetic Ed25519 key is not a blockchain address. Do not transfer funds.
          - button "Refresh registrations" [ref=e115] [cursor=pointer]
        - generic [ref=e116]:
          - generic [ref=e117]:
            - generic [ref=e118]: Wallet reference
            - textbox "Wallet reference" [ref=e119]:
              - /placeholder: wallet-reference
          - generic [ref=e120]:
            - generic [ref=e121]: Compliance case
            - textbox "Compliance case" [ref=e122]:
              - /placeholder: case-reference
          - generic [ref=e123]:
            - generic [ref=e124]: Asset and network
            - combobox "Asset and network" [ref=e125]:
              - option "USDT · TRON" [selected]
              - option "USDT · ETHEREUM"
              - option "USDC · ETHEREUM"
          - generic [ref=e126]:
            - generic [ref=e127]: Ed25519 public key (64 hex characters; never private)
            - textbox "Ed25519 public key (64 hex characters; never private)" [ref=e128]:
              - /placeholder: hex
          - button "Request registration" [disabled] [ref=e129]
        - paragraph [ref=e130]: No requests yet.
      - region "Native wallets" [ref=e131]:
        - generic [ref=e132]:
          - generic [ref=e133]:
            - heading "Native wallets" [level=2] [ref=e134]
            - paragraph [ref=e135]: Laboratory only. Network-account key control is not custody, chain state or fund authorization. Bitcoin/BIP-322 remains open.
          - button "Refresh native wallets" [ref=e136] [cursor=pointer]
        - generic [ref=e137]:
          - generic [ref=e138]:
            - generic [ref=e139]: Wallet reference
            - textbox "Wallet reference" [ref=e140]:
              - /placeholder: wallet-reference
          - generic [ref=e141]:
            - generic [ref=e142]: Compliance case
            - textbox "Compliance case" [ref=e143]:
              - /placeholder: case-reference
          - generic [ref=e144]:
            - generic [ref=e145]: Network
            - combobox "Network" [ref=e146]:
              - option "eip155:1"
              - option "eip155:137"
              - option "eip155:56"
              - option "eip155:42161"
              - option "eip155:10"
              - option "eip155:8453"
              - option "eip155:43114"
              - option "eip155:11155111" [selected]
              - option "tron:0x2b6653dc"
              - option "tron:0x94a9059e"
              - option "tron:0xcd8690dc"
              - option "solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp"
              - option "solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1"
              - option "solana:4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z"
          - generic [ref=e147]:
            - generic [ref=e148]: Account address
            - textbox "Account address" [ref=e149]:
              - /placeholder: account-address
          - button "Request native control" [disabled] [ref=e150]
        - article "Native browser-native" [ref=e151]:
          - generic [ref=e152]:
            - generic [ref=e153]:
              - strong [ref=e154]: browser-native
              - paragraph [ref=e155]: eip155:11155111 · order-case
            - generic [ref=e156]:
              - img [ref=e157]
              - text: Pending proof
          - paragraph [ref=e159]:
            - code [ref=e160]: "0x98b63a92a234172d4d34916f6fb0c7c01d9edc11"
          - button "Get native challenge" [ref=e162] [cursor=pointer]
          - generic [ref=e163]:
            - paragraph [ref=e164]: Sign the exact message with the external signer. Never enter private keys.
            - paragraph [ref=e165]:
              - code [ref=e166]: "DevOps Digital Assets - native wallet control v1 Domain: http://127.0.0.1:55502 Purpose: prove key control only; no transaction, transfer, token approval or financial authorization. Environment: isolated laboratory Organization: a Wallet reference: browser-native Compliance case: order-case Network: eip155:11155111 Account: 0x98b63a92a234172d4d34916f6fb0c7c01d9edc11 Nonce: 5x1xbal7IlLYPQ1EiulyASY9PqOLopv5X-KJT58yu14 Expires at Unix seconds: 1798751958"
            - paragraph [ref=e167]: "Expires (UTC): 2026-12-31T21:19:18.000Z"
            - generic [ref=e168]:
              - generic [ref=e169]: Native signature (128 or 130 hex; optional 0x prefix)
              - textbox "Native signature (128 or 130 hex; optional 0x prefix)" [ref=e170]:
                - /placeholder: hex
            - generic [ref=e171]:
              - button "Cancel" [ref=e172] [cursor=pointer]
              - button "Verify native proof" [disabled] [ref=e173]
        - article "Native native-evm" [ref=e174]:
          - generic [ref=e175]:
            - generic [ref=e176]:
              - strong [ref=e177]: native-evm
              - paragraph [ref=e178]: eip155:11155111 · order-case
            - generic [ref=e179]:
              - img [ref=e180]
              - text: Revoked
          - paragraph [ref=e184]:
            - code [ref=e185]: "0x4aa901571a81c2c8a3dd894fdac4bec5cfc0a2a3"
        - article "Native native-sol" [ref=e186]:
          - generic [ref=e187]:
            - generic [ref=e188]:
              - strong [ref=e189]: native-sol
              - paragraph [ref=e190]: solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1 · order-case
            - generic [ref=e191]:
              - img [ref=e192]
              - text: Rejected
          - paragraph [ref=e196]:
            - code [ref=e197]: BQ9m331KFtfQBrRu8n7rvieif211d9xtPhjC8dr1DTNm
        - article "Native native-wrong" [ref=e198]:
          - generic [ref=e199]:
            - generic [ref=e200]:
              - strong [ref=e201]: native-wrong
              - paragraph [ref=e202]: eip155:11155111 · order-case
            - generic [ref=e203]:
              - img [ref=e204]
              - text: Pending proof
          - paragraph [ref=e206]:
            - code [ref=e207]: "0x4aa901571a81c2c8a3dd894fdac4bec5cfc0a2a3"
          - button "Get native challenge" [ref=e209] [cursor=pointer]
      - region "Quotes" [ref=e210]:
        - generic [ref=e211]:
          - generic [ref=e212]:
            - heading "Quotes" [level=2] [ref=e213]
            - paragraph [ref=e214]: Laboratory · No real funds
          - button "Refresh quotes" [ref=e215] [cursor=pointer]
        - generic [ref=e216]:
          - heading "New request" [level=3] [ref=e217]
          - generic [ref=e218]:
            - generic [ref=e219]:
              - generic [ref=e220]:
                - text: Compliance reference
                - combobox "Compliance reference" [ref=e221]:
                  - option "Select an option" [selected]
                  - option "order-case · USD"
              - generic [ref=e222]:
                - text: Destination wallet
                - combobox "Destination wallet" [ref=e223]:
                  - option "Select an option" [selected]
                  - option "lab-wallet · USDT_TRON"
              - generic [ref=e224]:
                - text: Principal amount (no thousands separators)
                - textbox "Principal amount (no thousands separators)" [ref=e225]:
                  - /placeholder: "1000.00"
            - button "Request quote" [ref=e227] [cursor=pointer]
        - generic [ref=e228]:
          - heading "Organization quotes" [level=3] [ref=e229]
          - paragraph [ref=e230]: No quotes yet.
          - generic [ref=e231]:
            - button "Previous quotes" [disabled] [ref=e232]
            - button "More quotes" [disabled] [ref=e233]
        - generic [ref=e234]:
          - generic [ref=e235]:
            - text: Quote reference
            - textbox "Quote reference" [ref=e236]
          - button "View quote" [disabled] [ref=e237]
      - paragraph [ref=e238]: Authorized access has been checked in PostgreSQL.
      - link "Back to institutional workspace" [ref=e239] [cursor=pointer]:
        - /url: /en/workspace
      - paragraph [ref=e240]: To change organizations, sign out and sign in again.
      - button "Sign out" [ref=e241] [cursor=pointer]:
        - img [ref=e242]
        - text: Sign out
  - contentinfo [ref=e245]:
    - img [ref=e246]
    - text: Local laboratory · Real funds disabled
    - link "Design system" [ref=e249] [cursor=pointer]:
      - /url: /en/design-system
```

# Test source

```ts
  1  | import {test,expect} from '@playwright/test'
  2  | import type {Page} from '@playwright/test'
  3  | import {createPrivateKey,sign} from 'node:crypto'
  4  | import {execFileSync} from 'node:child_process'
  5  | import {mkdtempSync,writeFileSync,rmSync} from 'node:fs'
  6  | import {tmpdir} from 'node:os'
  7  | import {join} from 'node:path'
  8  | const password=process.env.DDA_PASSWORD
  9  | const second=process.env.DDA_SECOND
  10 | const apPassword=process.env.DDA_U03C_REVIEWER_PASSWORD
  11 | const apSecond=process.env.DDA_U03C_REVIEWER_SECOND
  12 | if(!password||!second||!apPassword||!apSecond)throw new Error('isolated synthetic identity fixture required')
  13 | const root='http://127.0.0.1:55502'
  14 | const cast='/home/wundah/.foundry/bin/cast'
  15 | async function login(page:Page,tenant:string,elevated=false,locale:'es'|'en'='es',approver=false){
  16 |  await page.goto('/'+locale+'/login')
  17 |  await page.getByLabel(locale==='es'?'Organización':'Organization',{exact:true}).fill(tenant)
  18 |  await page.getByRole('button',{name:locale==='es'?'Continuar con OIDC':'Continue with OIDC'}).click()
  19 |  await expect(page).toHaveURL(/^http:\/\/127\.0\.0\.1:55486\/interaction\//)
  20 |  await page.locator('input[name=password]').fill(approver?apPassword!:password!)
  21 |  if(elevated){
  22 |   await page.locator('summary').click()
  23 |   const challenge=await page.locator('code').innerText()
  24 |   if(!/^[0-9a-f]{64}$/.test(challenge))throw new Error('invalid fixture challenge')
  25 |   const key=createPrivateKey({format:'der',type:'pkcs8',key:Buffer.from('302e020100300506032b657004220420'+ (approver?apSecond:second),'hex')})
  26 |   const proof=sign(null,Buffer.from('DDA_LAB_LOGIN_V1:'+challenge),key).toString('base64')
  27 |   await page.locator('input[name=proof]').fill(proof)
  28 |  }
  29 |  await page.getByRole('button',{name:/^(Continuar|Continue)$/}).click()
  30 |  await expect.poll(async()=>page.url().startsWith(root+'/')||await page.getByRole('heading',{name:/^(Autorizar acceso|Authorize access)$/}).isVisible(),{timeout:10000}).toBe(true)
  31 |  for(let i=0;i<4;i++){
  32 |   if(page.url().startsWith(root+'/'))break
  33 |   const consent=page.getByRole('heading',{name:/^(Autorizar acceso|Authorize access)$/})
  34 |   await expect(consent).toBeVisible({timeout:8000})
  35 |   const previous=page.url()
  36 |   await page.getByRole('button',{name:/^(Continuar|Continue)$/}).click()
  37 |   await expect.poll(()=>page.url(),{timeout:8000}).not.toBe(previous)
  38 |  }
  39 |  await expect(page).toHaveURL(root+'/'+locale+'/workspace')
  40 | }
  41 | function foundry(dir:string,args:string[],password:string){
  42 |  return execFileSync(cast,args,{encoding:'utf8',env:{...process.env,CAST_PASSWORD:password},timeout:45000}).trim()
  43 | }
  44 | 
  45 | test('actual OIDC operator and reviewer admit independently signed native EVM control',async({page})=>{
  46 |  const dir=mkdtempSync(join(tmpdir(),'dda-native-ui-'))
  47 |  const pw=join(dir,'pw'), secret='native-ui-'+Date.now()
  48 |  writeFileSync(pw,secret)
  49 |  try{
  50 |   foundry(dir,['wallet','new',dir,'dda-native-ui'],secret)
  51 |   const key=join(dir,'dda-native-ui')
  52 |   const address=foundry(dir,['wallet','address','--keystore',key,'--password-file',pw],secret).toLowerCase()
  53 |   await login(page,'a',true,'en')
  54 |   await page.getByRole('link',{name:'Client portal'}).click()
  55 |   const panel=page.getByRole('region',{name:'Native wallets',exact:true})
  56 |   await panel.getByLabel('Wallet reference',{exact:true}).fill('browser-native')
  57 |   await panel.getByLabel('Compliance case',{exact:true}).fill('order-case')
  58 |   await panel.getByLabel('Network',{exact:true}).selectOption('eip155:11155111')
  59 |   await panel.getByLabel('Account address',{exact:true}).fill(address)
  60 |   await panel.getByRole('button',{name:'Request native control',exact:true}).click()
  61 |   const row=panel.getByRole('article',{name:'Native browser-native',exact:true})
  62 |   await expect(row.getByText('Pending proof',{exact:true})).toBeVisible()
  63 |   await row.getByRole('button',{name:'Get native challenge'}).click()
  64 |   const msg=await row.getByTestId('native-message').innerText()
> 65 |   expect(msg.startsWith('DevOps Digital Assets - native wallet control v1\n')).toBe(true)
     |                                                                                ^ Error: expect(received).toBe(expected) // Object.is equality
  66 |   expect(msg).toContain(address)
  67 |   const signature=foundry(dir,['wallet','sign','--keystore',key,'--password-file',pw,msg],secret)
  68 |   await row.getByLabel('Native signature (128 or 130 hex; optional 0x prefix)').fill(signature)
  69 |   await row.getByRole('button',{name:'Verify native proof'}).click()
  70 |   await expect(row.getByText('Pending review',{exact:true})).toBeVisible()
  71 |   await page.getByRole('button',{name:'Sign out',exact:true}).click()
  72 |   await expect(page).toHaveURL(root+'/en/login')
  73 |   await login(page,'a',true,'en',true)
  74 |   await page.getByRole('link',{name:'Operations center'}).click()
  75 |   const review=page.getByRole('region',{name:'Native wallet review',exact:true})
  76 |   const proposal=review.getByRole('article',{name:'Native browser-native',exact:true})
  77 |   await expect(proposal.getByText('Pending review',{exact:true})).toBeVisible()
  78 |   await proposal.getByRole('button',{name:'Admit native control'}).click()
  79 |   await page.getByRole('dialog').getByRole('button',{name:'Admit native control'}).click()
  80 |   await expect(proposal.getByText('Admitted in laboratory',{exact:true})).toBeVisible()
  81 |   await review.getByRole('button',{name:'Audit historical proofs'}).click()
  82 |   await expect(review.getByText('NOT_NATIVE_CHAIN_PROOF')).toBeVisible()
  83 |   await page.setViewportSize({width:360,height:900})
  84 |   expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
  85 |  }finally{rmSync(dir,{recursive:true,force:true})}
  86 | })
  87 | 
```
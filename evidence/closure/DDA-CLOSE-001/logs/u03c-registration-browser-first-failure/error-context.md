# Instructions

- Following Playwright test failed.
- Explain why, be concise, respect Playwright best practices.
- Provide a snippet of code with the fix, if possible.

# Test info

- Name: portal-registration.spec.ts >> actual OIDC separate operator and reviewer admit externally signed laboratory wallet
- Location: tests/portal-registration.spec.ts:38:1

# Error details

```
TypeError: Cannot read properties of undefined (reading 'some')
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
          - definition [ref=e48]: Dec 31, 2026, 9:10 PM UTC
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
          - strong [ref=e62]: "4"
        - paragraph [ref=e63]: Order details require the approver role and current MFA.
      - region "Wallets" [ref=e64]:
        - generic [ref=e65]:
          - generic [ref=e66]:
            - heading "Wallets" [level=2] [ref=e67]
            - paragraph [ref=e68]: "Laboratory: synthetic Ed25519 keys. These are not blockchain addresses and cannot receive transfers."
          - button "Refresh wallets" [ref=e69] [cursor=pointer]
        - article "browser-order-wallet" [ref=e70]:
          - generic [ref=e71]:
            - generic [ref=e72]:
              - strong [ref=e73]: browser-order-wallet
              - paragraph [ref=e74]: USDT · TRON
            - generic [ref=e75]:
              - img [ref=e76]
              - text: Allowlisted
          - button "Verify key ownership" [ref=e79] [cursor=pointer]
        - article "browser-registration" [ref=e80]:
          - generic [ref=e81]:
            - generic [ref=e82]:
              - strong [ref=e83]: browser-registration
              - paragraph [ref=e84]: USDT · TRON
            - generic [ref=e85]:
              - img [ref=e86]
              - text: Laboratory key verified
        - article "browser-wallet" [ref=e89]:
          - generic [ref=e90]:
            - generic [ref=e91]:
              - strong [ref=e92]: browser-wallet
              - paragraph [ref=e93]: USDT · TRON
            - generic [ref=e94]:
              - img [ref=e95]
              - text: Revoked
        - article "lab-wallet" [ref=e99]:
          - generic [ref=e100]:
            - generic [ref=e101]:
              - strong [ref=e102]: lab-wallet
              - paragraph [ref=e103]: USDT · TRON
            - generic [ref=e104]:
              - img [ref=e105]
              - text: Allowlisted
          - button "Verify key ownership" [ref=e108] [cursor=pointer]
        - article "u03c-expired" [ref=e109]:
          - generic [ref=e110]:
            - generic [ref=e111]:
              - strong [ref=e112]: u03c-expired
              - paragraph [ref=e113]: USDT · ETHEREUM
            - generic [ref=e114]:
              - img [ref=e115]
              - text: Revoked
        - article "u03c-verified" [ref=e119]:
          - generic [ref=e120]:
            - generic [ref=e121]:
              - strong [ref=e122]: u03c-verified
              - paragraph [ref=e123]: USDT · TRON
            - generic [ref=e124]:
              - img [ref=e125]
              - text: Revoked
        - article "u03c-weak-legacy" [ref=e129]:
          - generic [ref=e130]:
            - generic [ref=e131]:
              - strong [ref=e132]: u03c-weak-legacy
              - paragraph [ref=e133]: USDT · TRON
            - generic [ref=e134]:
              - img [ref=e135]
              - text: Revoked
      - region "Wallet registration" [ref=e139]:
        - generic [ref=e140]:
          - generic [ref=e141]:
            - heading "Wallet registration" [level=2] [ref=e142]
            - paragraph [ref=e143]: Laboratory only. A synthetic Ed25519 key is not a blockchain address. Do not transfer funds.
          - button "Refresh registrations" [ref=e144] [cursor=pointer]
        - generic [ref=e145]:
          - generic [ref=e146]:
            - generic [ref=e147]: Wallet reference
            - textbox "Wallet reference" [ref=e148]:
              - /placeholder: wallet-reference
          - generic [ref=e149]:
            - generic [ref=e150]: Compliance case
            - textbox "Compliance case" [ref=e151]:
              - /placeholder: case-reference
          - generic [ref=e152]:
            - generic [ref=e153]: Asset and network
            - combobox "Asset and network" [ref=e154]:
              - option "USDT · TRON" [selected]
              - option "USDT · ETHEREUM"
              - option "USDC · ETHEREUM"
          - generic [ref=e155]:
            - generic [ref=e156]: Ed25519 public key (64 hex characters; never private)
            - textbox "Ed25519 public key (64 hex characters; never private)" [ref=e157]:
              - /placeholder: hex
          - button "Request registration" [disabled] [ref=e158]
        - article "Registration browser-registration" [ref=e159]:
          - generic [ref=e160]:
            - generic [ref=e161]:
              - strong [ref=e162]: browser-registration
              - paragraph [ref=e163]: USDT · TRON · order-case
            - generic [ref=e164]:
              - img [ref=e165]
              - text: Admitted in laboratory
          - paragraph [ref=e168]:
            - text: "SHA-256 fingerprint:"
            - code [ref=e169]: a5f1e611b9d8bc6bf94889b3db1770c67d0b47666e6dc5b2d2617f22781d07b7
      - region "Quotes" [ref=e170]:
        - generic [ref=e171]:
          - generic [ref=e172]:
            - heading "Quotes" [level=2] [ref=e173]
            - paragraph [ref=e174]: Laboratory · No real funds
          - button "Refresh quotes" [ref=e175] [cursor=pointer]
        - alert [ref=e176]:
          - generic [ref=e177]:
            - img [ref=e178]
            - text: Request limit reached. Wait and check again.
        - generic [ref=e182]:
          - generic [ref=e183]:
            - text: Quote reference
            - textbox "Quote reference" [ref=e184]
          - button "View quote" [disabled] [ref=e185]
      - paragraph [ref=e186]: Authorized access has been checked in PostgreSQL.
      - link "Back to institutional workspace" [ref=e187] [cursor=pointer]:
        - /url: /en/workspace
      - paragraph [ref=e188]: To change organizations, sign out and sign in again.
      - button "Sign out" [ref=e189] [cursor=pointer]:
        - img [ref=e190]
        - text: Sign out
  - contentinfo [ref=e193]:
    - img [ref=e194]
    - text: Local laboratory · Real funds disabled
    - link "Design system" [ref=e197] [cursor=pointer]:
      - /url: /en/design-system
```

# Test source

```ts
  1  | import {test,expect} from '@playwright/test'
  2  | import type {Page} from '@playwright/test'
  3  | import {createPrivateKey,sign,generateKeyPairSync} from 'node:crypto'
  4  | const password=process.env.DDA_PASSWORD
  5  | const second=process.env.DDA_SECOND
  6  | const apPassword=process.env.DDA_U03C_REVIEWER_PASSWORD
  7  | const apSecond=process.env.DDA_U03C_REVIEWER_SECOND
  8  | if(!password||!second||!apPassword||!apSecond)throw new Error('isolated synthetic identity fixture required')
  9  | const root='http://127.0.0.1:55502'
  10 | async function login(page:Page,tenant:string,elevated=false,locale:'es'|'en'='es',approver=false){
  11 |  await page.goto('/'+locale+'/login')
  12 |  await page.getByLabel(locale==='es'?'Organización':'Organization',{exact:true}).fill(tenant)
  13 |  await page.getByRole('button',{name:locale==='es'?'Continuar con OIDC':'Continue with OIDC'}).click()
  14 |  await expect(page).toHaveURL(/^http:\/\/127\.0\.0\.1:55486\/interaction\//)
  15 |  await page.locator('input[name=password]').fill(approver?apPassword!:password!)
  16 |  if(elevated){
  17 |   await page.locator('summary').click()
  18 |   const challenge=await page.locator('code').innerText()
  19 |   if(!/^[0-9a-f]{64}$/.test(challenge))throw new Error('invalid fixture challenge')
  20 |   const key=createPrivateKey({format:'der',type:'pkcs8',key:Buffer.from('302e020100300506032b657004220420'+ (approver?apSecond:second),'hex')})
  21 |   const proof=sign(null,Buffer.from('DDA_LAB_LOGIN_V1:'+challenge),key).toString('base64')
  22 |   await page.locator('input[name=proof]').fill(proof)
  23 |  }
  24 |  await page.getByRole('button',{name:/^(Continuar|Continue)$/}).click()
  25 |  await expect.poll(async()=>page.url().startsWith(root+'/')||await page.getByRole('heading',{name:/^(Autorizar acceso|Authorize access)$/}).isVisible(),{timeout:10000}).toBe(true)
  26 |  for(let i=0;i<4;i++){
  27 |   if(page.url().startsWith(root+'/'))break
  28 |   const consent=page.getByRole('heading',{name:/^(Autorizar acceso|Authorize access)$/})
  29 |   await expect(consent).toBeVisible({timeout:8000})
  30 |   const previous=page.url()
  31 |   await page.getByRole('button',{name:/^(Continuar|Continue)$/}).click()
  32 |   await expect.poll(()=>page.url(),{timeout:8000}).not.toBe(previous)
  33 |  }
  34 |  await expect(page).toHaveURL(root+'/'+locale+'/workspace')
  35 | }
  36 | 
  37 | 
  38 | test('actual OIDC separate operator and reviewer admit externally signed laboratory wallet',async({page})=>{
  39 |  const k=generateKeyPairSync('ed25519'),pub=k.publicKey.export({type:'spki',format:'der'}).subarray(-32).toString('hex')
  40 |  await login(page,'a',true,'en')
  41 |  await page.getByRole('link',{name:'Client portal'}).click()
  42 |  const panel=page.getByRole('region',{name:'Wallet registration',exact:true})
  43 |  await panel.getByLabel('Wallet reference',{exact:true}).fill('browser-registration')
  44 |  await panel.getByLabel('Compliance case',{exact:true}).fill('order-case')
  45 |  await panel.getByLabel('Ed25519 public key (64 hex characters; never private)',{exact:true}).fill(pub)
  46 |  await panel.getByRole('button',{name:'Request registration',exact:true}).click()
  47 |  const row=panel.getByRole('article',{name:'Registration browser-registration',exact:true})
  48 |  await expect(row.getByText('Pending proof',{exact:true})).toBeVisible()
  49 |  await row.getByRole('button',{name:'Get registration challenge'}).click()
  50 |  const msg=await row.getByTestId('registration-message').innerText()
  51 |  expect(msg).toContain('DDA_LAB_NEW_WALLET_V1:a:browser-registration:USDT_TRON:order-case:')
  52 |  await row.getByLabel('Registration signature (unpadded base64url)').fill(sign(null,Buffer.from(msg),k.privateKey).toString('base64url'))
  53 |  await row.getByRole('button',{name:'Verify registration proof'}).click()
  54 |  await expect(row.getByText('Pending review',{exact:true})).toBeVisible()
  55 |  expect((await (await page.request.get('/portal-api/client/quote-options')).json()).wallets.some((w:{wallet_ref:string})=>w.wallet_ref==='browser-registration')).toBe(false)
  56 |  await page.getByRole('button',{name:'Sign out',exact:true}).click()
  57 |  await expect(page).toHaveURL(root+'/en/login')
  58 |  await login(page,'a',true,'en',true)
  59 |  await page.getByRole('link',{name:'Operations center'}).click()
  60 |  const review=page.getByRole('region',{name:'Wallet review',exact:true})
  61 |  const proposal=review.getByRole('article',{name:'Registration browser-registration',exact:true})
  62 |  await expect(proposal.getByText('Pending review',{exact:true})).toBeVisible()
  63 |  await proposal.getByRole('button',{name:'Admit laboratory wallet'}).click()
  64 |  await page.getByRole('dialog').getByRole('button',{name:'Admit laboratory wallet'}).click()
  65 |  await expect(proposal.getByText('Admitted in laboratory',{exact:true})).toBeVisible()
  66 |  await page.setViewportSize({width:360,height:900})
  67 |  expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
  68 |  await page.getByRole('button',{name:'Sign out',exact:true}).click()
  69 |  await expect(page).toHaveURL(root+'/en/login')
  70 |  await login(page,'a',true,'en')
  71 |  await page.getByRole('link',{name:'Client portal'}).click()
  72 |  await expect(page.getByRole('region',{name:'Wallets',exact:true}).getByRole('article',{name:'browser-registration',exact:true}).getByText('Laboratory key verified')).toBeVisible()
> 73 |  expect((await (await page.request.get('/portal-api/client/quote-options')).json()).wallets.some((w:{wallet_ref:string})=>w.wallet_ref==='browser-registration')).toBe(true)
     |                                                                                             ^ TypeError: Cannot read properties of undefined (reading 'some')
  74 | })
  75 | 
```
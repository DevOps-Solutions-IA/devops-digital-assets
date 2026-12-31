# Instructions

- Following Playwright test failed.
- Explain why, be concise, respect Playwright best practices.
- Provide a snippet of code with the fix, if possible.

# Test info

- Name: portal.spec.ts >> approver without MFA cannot read details; viewer empty; admin denied
- Location: tests/portal.spec.ts:86:1

# Error details

```
Error: expect(page).toHaveURL(expected) failed

Expected pattern: /^http:\/\/127\.0\.0\.1:55486\/interaction\//
Received string:  "http://127.0.0.1:55502/en/login"
Timeout: 5000ms

Call log:
  - Expect "toHaveURL" with timeout 5000ms
    14 × unexpected value "http://127.0.0.1:55502/en/login"

```

```yaml
- banner:
  - link "DEVOPS Digital Assets":
    - /url: /en/workspace
    - strong: DEVOPS
    - text: Digital Assets
  - group "Language":
    - button "ES"
    - button "EN" [pressed]
  - button "Change theme"
- main:
  - heading "Institutional access" [level=1]
  - paragraph: Sign in with your organization. Identity is verified through the local OIDC issuer.
  - text: Organization
  - textbox "Organization":
    - /placeholder: Organization code
    - text: d
  - alert: Sign out of the existing session before changing organizations.
  - button "Continue with OIDC"
- contentinfo:
  - text: Local laboratory · Real funds disabled
  - link "Design system":
    - /url: /en/design-system
```

# Test source

```ts
  1   | import {test,expect} from '@playwright/test'
  2   | import type {Page} from '@playwright/test'
  3   | import {createPrivateKey,sign} from 'node:crypto'
  4   | import {execFileSync} from 'node:child_process'
  5   | const password=process.env.DDA_PASSWORD
  6   | const second=process.env.DDA_SECOND
  7   | if(!password||!second)throw new Error('isolated synthetic identity fixture required')
  8   | const root='http://127.0.0.1:55502'
  9   | async function login(page:Page,tenant:string,elevated=false,locale:'es'|'en'='es'){
  10  |  await page.goto('/'+locale+'/login')
  11  |  await page.getByLabel(locale==='es'?'Organización':'Organization',{exact:true}).fill(tenant)
  12  |  await page.getByRole('button',{name:locale==='es'?'Continuar con OIDC':'Continue with OIDC'}).click()
> 13  |  await expect(page).toHaveURL(/^http:\/\/127\.0\.0\.1:55486\/interaction\//)
      |                     ^ Error: expect(page).toHaveURL(expected) failed
  14  |  await page.locator('input[name=password]').fill(password!)
  15  |  if(elevated){
  16  |   await page.locator('summary').click()
  17  |   const challenge=await page.locator('code').innerText()
  18  |   if(!/^[0-9a-f]{64}$/.test(challenge))throw new Error('invalid fixture challenge')
  19  |   const key=createPrivateKey({format:'der',type:'pkcs8',key:Buffer.from('302e020100300506032b657004220420'+second,'hex')})
  20  |   const proof=sign(null,Buffer.from('DDA_LAB_LOGIN_V1:'+challenge),key).toString('base64')
  21  |   await page.locator('input[name=proof]').fill(proof)
  22  |  }
  23  |  await page.getByRole('button',{name:/^(Continuar|Continue)$/}).click()
  24  |  await expect.poll(async()=>page.url().startsWith(root+'/')||await page.getByRole('heading',{name:/^(Autorizar acceso|Authorize access)$/}).isVisible(),{timeout:10000}).toBe(true)
  25  |  for(let i=0;i<4;i++){
  26  |   if(page.url().startsWith(root+'/'))break
  27  |   const consent=page.getByRole('heading',{name:/^(Autorizar acceso|Authorize access)$/})
  28  |   await expect(consent).toBeVisible({timeout:8000})
  29  |   const previous=page.url()
  30  |   await page.getByRole('button',{name:/^(Continuar|Continue)$/}).click()
  31  |   await expect.poll(()=>page.url(),{timeout:8000}).not.toBe(previous)
  32  |  }
  33  |  await expect(page).toHaveURL(root+'/'+locale+'/workspace')
  34  | }
  35  | 
  36  | test('operator sees only own aggregate and denies tampering; bilingual portal',async({page})=>{
  37  |  await login(page,'a',false,'es')
  38  |  await page.getByRole('link',{name:'Portal de cliente'}).click()
  39  |  await expect(page.getByTestId('portal-order-count')).toHaveText('2')
  40  |  await expect(page.getByText('El detalle de órdenes requiere rol aprobador y MFA vigente.')).toBeVisible()
  41  |  expect((await page.request.get('/portal-api/client/orders?before=0&limit=5')).status()).toBe(403)
  42  |  expect((await page.request.get('/portal-api/client/overview?tenant=b')).status()).toBe(400)
  43  |  expect((await page.request.get('/portal-api/client/overview',{headers:{Origin:'http://127.0.0.1:9999'}})).status()).toBe(403)
  44  |  const summary=await (await page.request.get('/portal-api/client/overview')).json()
  45  |  expect(summary).toEqual({approved_order_count:'2',can_read_orders:false,mode:'LAB_ONLY',real_funds:false})
  46  |  await page.getByRole('button',{name:'EN',exact:true}).click()
  47  |  await expect(page.getByRole('heading',{name:'Activity overview'})).toBeVisible()
  48  |  await expect(page.getByTestId('portal-order-count')).toHaveText('2')
  49  |  const oldCookie=(await page.context().cookies()).find(c=>c.name==='dda_web')
  50  |  expect(Boolean(oldCookie?.httpOnly)).toBe(true)
  51  |  await page.getByRole('button',{name:'Sign out'}).click()
  52  |  await expect(page).toHaveURL(root+'/en/login')
  53  |  expect((await page.request.get('/portal-api/client/overview')).status()).toBe(401)
  54  |  expect((await page.request.get('/portal-api/client/overview',{headers:{Cookie:'dda_web='+oldCookie!.value}})).status()).toBe(401)
  55  | })
  56  | test('real MFA approver sees exact large amounts, tenant isolation and mobile',async({page})=>{
  57  |  await login(page,'c',true,'en')
  58  |  await page.getByRole('link',{name:'Client portal'}).click()
  59  |  await expect(page.getByTestId('portal-order-count')).toHaveText('6')
  60  |  await expect(page.getByText('9,007,199,254,740,993.00 USD',{exact:true})).toHaveCount(2)
  61  |  await expect(page.getByText('1,234,567,890,123.456789 USDT',{exact:true})).toBeVisible()
  62  |  await expect(page.getByText('Network: TRON',{exact:true})).toHaveCount(5)
  63  |  const r=await page.request.get('/portal-api/client/orders?before=0&limit=5')
  64  |  expect(r.status()).toBe(200)
  65  |  const data=await r.json()
  66  |  expect(data.items).toHaveLength(5)
  67  |  expect(data.items[0].quote_id).toBe('portal-c-1')
  68  |  expect(Object.keys(data.items[0]).sort()).toEqual(['approved_at','delivery','fee','order_id','principal','quote_id','status','total'])
  69  |  expect(data.items[0].principal).toEqual({asset:'USD',minor_units:'900719925474099300',scale:2,network:'FIAT'})
  70  |  expect(JSON.stringify(data)).not.toContain('portal-a-')
  71  |  expect((await page.request.get('/portal-api/client/orders?before=0&limit=21')).status()).toBe(400)
  72  |  expect((await page.request.get('/portal-api/client/orders?before=9223372036854775808&limit=5')).status()).toBe(400)
  73  |  expect((await page.request.get('/portal-api/client/orders?before=0&limit=5&tenant=a')).status()).toBe(400)
  74  |  expect((await page.request.get('/portal-api/client/orders?before=0&before=2&limit=5')).status()).toBe(400)
  75  |  expect(data.next_before).not.toBeNull()
  76  |  await page.getByRole('button',{name:'Next',exact:true}).click()
  77  |  await expect(page.getByText('Quote: portal-c-0a',{exact:true})).toBeVisible()
  78  |  await expect(page.getByText('Quote: portal-c-1',{exact:true})).toHaveCount(0)
  79  |  await page.getByRole('button',{name:'Previous',exact:true}).click()
  80  |  await expect(page.getByText('Quote: portal-c-1',{exact:true})).toBeVisible()
  81  | 
  82  |  await page.setViewportSize({width:360,height:900})
  83  |  expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
  84  |  if(process.env.DDA_U03_SCREENSHOTS)await page.screenshot({path:process.env.DDA_U03_SCREENSHOTS+'/u03a-approver-mobile.png',fullPage:true})
  85  | })
  86  | test('approver without MFA cannot read details; viewer empty; admin denied',async({page})=>{
  87  |  await login(page,'c',false,'en')
  88  |  await page.getByRole('link',{name:'Client portal'}).click()
  89  |  await expect(page.getByTestId('portal-order-count')).toHaveText('6')
  90  |  expect((await page.request.get('/portal-api/client/orders?before=0&limit=5')).status()).toBe(403)
  91  |  await page.getByRole('button',{name:'Sign out'}).click()
  92  |  await login(page,'d',false,'en')
  93  |  await page.getByRole('link',{name:'Client portal'}).click()
  94  |  await expect(page.getByTestId('portal-order-count')).toHaveText('0')
  95  |  await page.getByRole('button',{name:'Sign out'}).click()
  96  |  await login(page,'b',true,'en')
  97  |  expect((await page.request.get('/portal-api/client/overview')).status()).toBe(403)
  98  |  expect((await page.request.get('/portal-api/client/orders?before=0&limit=5')).status()).toBe(403)
  99  | })
  100 | test('actual database outage removes values and fails closed',async({page})=>{
  101 |  const path=process.env.DDA_U03_DATA
  102 |  if(!path||!/^\/.+\/target\/pg-portal-u03a\.[A-Za-z0-9]+\/data$/.test(path))throw new Error('isolated portal lab required')
  103 |  await login(page,'a',false,'en')
  104 |  await page.getByRole('link',{name:'Client portal'}).click()
  105 |  await expect(page.getByTestId('portal-order-count')).toHaveText('2')
  106 |  execFileSync('/usr/lib/postgresql/18/bin/pg_ctl',['-D',path,'-m','fast','-w','stop'],{stdio:'ignore'})
  107 |  expect((await page.request.get('/portal-api/client/overview')).status()).toBe(503)
  108 |  expect((await page.request.get('/portal-api/session')).status()).toBe(503)
  109 |  const anonymous=await page.context().request.post('/portal-api/login',{headers:{Origin:root},data:{tenant:'a',locale:'en'}})
  110 |  expect(anonymous.status()).toBe(503)
  111 |  await page.getByRole('button',{name:'Refresh',exact:true}).click()
  112 |  await expect(page.getByRole('region',{name:'Activity overview'}).getByRole('alert')).toContainText('Previous data was hidden')
  113 |  await expect(page.getByTestId('portal-order-count')).toHaveCount(0)
```
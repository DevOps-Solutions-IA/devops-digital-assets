import {test,expect} from '@playwright/test'
test('actual database outage speaks fail closed',async({page})=>{
 await page.goto('/es/design-system')
 await expect(page.getByText('Servicio no disponible',{exact:true})).toBeVisible()
 await expect(page.getByText('Servicio disponible',{exact:true})).toHaveCount(0)
 await page.getByRole('button',{name:'Actualizar estado'}).click()
 await expect(page.getByText('Servicio no disponible',{exact:true})).toBeVisible()
 const res=await page.request.get('/v1/health')
 expect(res.status()).toBe(503)
})

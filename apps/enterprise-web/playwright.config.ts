import {defineConfig,devices} from '@playwright/test'
export default defineConfig({
 testDir:'tests',testMatch:'**/*.spec.ts',fullyParallel:false,workers:1,retries:0,reporter:'line',
 use:{baseURL:'http://127.0.0.1:55502',reducedMotion:'reduce',trace:'retain-on-failure',screenshot:'only-on-failure'},
 projects:[{name:'chromium',use:{...devices['Desktop Chrome']}}],
 expect:{toHaveScreenshot:{animations:'disabled',maxDiffPixelRatio:0.001}}
})

import {defineConfig} from 'vite'
import react from '@vitejs/plugin-react'
import {fileURLToPath, URL} from 'node:url'
const healthProxy = {
  '^/v1/(health|live)$': {target:'http://127.0.0.1:55492', changeOrigin:true},
  '^/portal-api/': {target:'http://127.0.0.1:55487', changeOrigin:true}
}
export default defineConfig({
  plugins:[react()],
  server:{host:'127.0.0.1',port:55502,strictPort:true,proxy:healthProxy,fs:{strict:true,allow:[fileURLToPath(new URL('.',import.meta.url)),fileURLToPath(new URL('../../packages/design-tokens',import.meta.url))]}},
  preview:{host:'127.0.0.1',port:55502,strictPort:true,proxy:healthProxy}
})

import {describe,it,expect} from 'vitest'
import {parseDocument,parseDocumentPage,parseHistory} from '../src/documents'
const principal={asset:'USD',network:'FIAT',scale:2,minor_units:'100000000'}
const fee={...principal,minor_units:'2100000'}
const iva={...principal,minor_units:'399000'}
const digest='a'.repeat(64)
const row={order_id:'4',kind:'INVOICE_LAB',digest,legal_invoice:false,status:'COMPENSATED_LAB',principal,fee,iva}
describe('portal document projection',()=>{
 it('accepts sanitized invoice page and authorized download',()=>{
  expect(parseDocumentPage({items:[row],next_before:null,mode:'LAB_ONLY',real_funds:false}).items[0]?.fee.minor_units).toBe('2100000')
  expect(parseDocument({...row,rounding:'HALF_UP_V1',mode:'LAB_ONLY',real_funds:false}).legal_invoice).toBe(false)
  expect(parseDocument({...row,kind:'CREDIT_LAB',rounding:'HALF_UP_V1',mode:'LAB_ONLY',real_funds:false,reverses_digest:digest}).reverses_digest).toBe(digest)
 })
 it('rejects leaks, legal claims, invalid money and cursor',()=>{
  for(const v of [{items:[{...row,estimated_own_cost:'1'}],next_before:null,mode:'LAB_ONLY',real_funds:false},{items:[{...row,legal_invoice:true}],next_before:null,mode:'LAB_ONLY',real_funds:false},{items:[{...row,principal:{...principal,minor_units:1}}],next_before:null,mode:'LAB_ONLY',real_funds:false},{items:[row],next_before:'4:INVOICE_LAB',mode:'LAB_ONLY',real_funds:true}])expect(()=>parseDocumentPage(v)).toThrow()
  expect(()=>parseDocument({...row,rounding:'HALF_UP_V1',mode:'LAB_ONLY',real_funds:false,net:'1'})).toThrow()
 })
 it('accepts history without statement internals',()=>{
  const hist={order_id:'4',status:'COMPENSATED_LAB',uncertainty:false,compensated:true,statements:[{kind:'BANK',status:'CONFIRMED',amount:principal,original_amount:principal,corrected:false}],documents:[{kind:'INVOICE_LAB',digest}],mode:'LAB_ONLY',real_funds:false}
  expect(parseHistory(hist).compensated).toBe(true)
  expect(()=>parseHistory({...hist,statements:[{kind:'BANK',status:'CONFIRMED',amount:principal,original_amount:principal,corrected:false,reference:'secret'}]})).toThrow()
  expect(()=>parseHistory({...hist,statements:[{kind:'BANK',status:'CONFIRMED',amount:principal}]})).toThrow()
  expect(parseHistory({...hist,statements:[{kind:'BANK',status:'CONFIRMED',amount:principal,original_amount:{...principal,minor_units:'1'},corrected:true}]}).statements[0]?.corrected).toBe(true)
  expect(()=>parseHistory({...hist,uncertainty:true})).toThrow()
 })
})

import {describe,it,expect} from 'vitest'
import {formatMoney,parseMoney,parseOverview,parseOrderPage} from '../src/portal'
const principal={asset:'USD',network:'FIAT',scale:2,minor_units:'900719925474099300'}
const delivery={asset:'USDT_TRON',network:'TRON',scale:6,minor_units:'1234567890123456789'}
const row={order_id:'4',quote_id:'portal-c-1',approved_at:1797650000,status:'AWAITING_WALLET_AND_FUNDING',principal,fee:{...principal,minor_units:'0'},total:principal,delivery}
describe('portal read projection',()=>{
 it('formats large exact principal and delivery without Number conversion',()=>{
  expect(formatMoney(parseMoney(principal),'en')).toBe('9,007,199,254,740,993.00 USD')
  expect(formatMoney(parseMoney(delivery),'en')).toBe('1,234,567,890,123.456789 USDT')
  expect(formatMoney(parseMoney({...principal,minor_units:'1'}),'es')).toBe('0,01 USD')
 })
 it('denies invalid amount, network, scale and unexpected fields',()=>{
  for(const v of [{...principal,minor_units:'18446744073709551616'},{...principal,minor_units:'01'},{...principal,minor_units:1},{...delivery,network:'ETHEREUM'},{...delivery,scale:2},{...principal,private_cost:'1'}])expect(()=>parseMoney(v)).toThrow()
 })
 it('requires laboratory mode and an exact overview shape',()=>{
  const good={approved_order_count:'2',can_read_orders:false,mode:'LAB_ONLY',real_funds:false}
  expect(parseOverview(good)).toEqual(good)
  for(const v of [{...good,real_funds:true},{...good,approved_order_count:2},{...good,tenant:'other'}])expect(()=>parseOverview(v)).toThrow()
 })
 it('accepts a bounded page and rejects invalid status, mismatched asset, leaks and cursor',()=>{
  expect(parseOrderPage({items:[row],next_before:'4'}).items[0]?.total.minor_units).toBe(principal.minor_units)
  expect(parseOrderPage({items:[],next_before:null}).items).toEqual([])
  for(const v of [{items:[{...row,status:'PAID'}],next_before:null},{items:[{...row,fee:delivery}],next_before:null},{items:[{...row,terms_hash:'private'}],next_before:null},{items:[row],next_before:'3'},{items:[row,row],next_before:null},{items:Array(21).fill(row),next_before:null}])expect(()=>parseOrderPage(v)).toThrow()
 })
})

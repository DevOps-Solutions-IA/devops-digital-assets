import {describe,it,expect} from 'vitest'
import {normalizeFiat,parseQuote,parseQuotePage,parseOptions} from '../src/quotes'
const money={asset:'USD',minor_units:'900719925474099300',network:'FIAT',scale:2}
const q={quote_id:'q',principal:money,fee:{...money,minor_units:'1'},total:{...money,minor_units:'900719925474099301'},delivery:{asset:'USDT_TRON',minor_units:'1234567890123456789',network:'TRON',scale:6},terms_hash:'a'.repeat(64),expires_at:1700000000,wallet_ref:'wallet',fee_bps:160}
describe('quote contract',()=>{
 it('normalizes exact fiat text without rounding or floats',()=>{expect(normalizeFiat('9007199254740993,00')).toBe('900719925474099300');expect(normalizeFiat('0.01')).toBe('1');for(const v of ['0','1.234','1e3','-1','1,000.00','184467440737095516.16'])expect(normalizeFiat(v)).toBeNull()})
 it('preserves exact money and rejects private cost and invalid network',()=>{expect(parseQuote(q)).toEqual(q);expect(()=>parseQuote({...q,margin:'1'})).toThrow();expect(()=>parseQuote({...q,delivery:{...q.delivery,network:'ETHEREUM'}})).toThrow()})
 it('rejects malformed status and wrong cursor',()=>{const row={quote_id:'q',status:'ACCEPTED',expires_at:1700000000};expect(parseQuotePage({items:[row],next_before:null}).items[0]).toEqual(row);expect(()=>parseQuotePage({items:[{...row,status:'FUNDED'}],next_before:null})).toThrow();expect(()=>parseQuotePage({items:[row],next_before:'x'})).toThrow()})
 it('options are client-safe references only',()=>{expect(parseOptions({cases:[{case_ref:'x',asset:'USD'}],wallets:[{wallet_ref:'y',asset:'USDT_TRON'}]}).wallets[0]?.wallet_ref).toBe('y');expect(()=>parseOptions({cases:[],wallets:[{wallet_ref:'y',asset:'USDT_TRON',private_key:'no'}]})).toThrow()})
})

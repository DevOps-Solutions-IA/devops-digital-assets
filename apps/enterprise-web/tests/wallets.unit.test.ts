import {describe,it,expect} from 'vitest'
import {parseWalletPage,parseChallenge,parseFunding,parseOrderChallenge} from '../src/wallets'
const wallet={wallet_ref:'lab-wallet',asset:'USDT_TRON',status:'ALLOWLISTED'}
const page={items:[wallet],next_after:null,mode:'LAB_ONLY'}
const funding={order_id:'1',quote_id:'quote',wallet_ref:'lab-wallet',principal_asset:'USD',principal_units:'900719925474099300',fee_units:'1',total_units:'900719925474099301',delivery_asset:'USDT_TRON',delivery_units:'1234567890123456789',expires_at:2000000000,reference:null,order_status:'AWAITING_WALLET_AND_FUNDING',wallet_status:'ALLOWLISTED',order_proof_active:false,mode:'LAB_ONLY',transfer_allowed:false}
describe('laboratory wallets and funding projection',()=>{
 it('parses only safe metadata',()=>{expect(parseWalletPage(page).items).toEqual([wallet]);expect(()=>parseWalletPage({...page,items:[{...wallet,public_key:'hidden'}]})).toThrow()})
 it('rejects invalid cursor, asset or status',()=>{expect(()=>parseWalletPage({...page,next_after:'other'})).toThrow();expect(()=>parseWalletPage({...page,items:[{...wallet,asset:'ETH'}]})).toThrow();expect(()=>parseWalletPage({...page,items:[{...wallet,status:'VERIFIED_CHAIN'}]})).toThrow()})
 it('parses single challenge without credentials',()=>{const c={nonce:'a'.repeat(43),expires_at:2000000000,message:'DDA_LAB_KEY_CONTROL_V1:synthetic',mode:'LAB_ONLY'};expect(parseChallenge(c).nonce).toBe(c.nonce);expect(()=>parseChallenge({...c,private_key:'forbidden'})).toThrow()})
 it('preserves exact order amounts and rejects live instructions',()=>{expect(parseFunding(funding).total.minor_units).toBe(funding.total_units);expect(parseFunding(funding).delivery.network).toBe('TRON');expect(()=>parseFunding({...funding,transfer_allowed:true})).toThrow();expect(()=>parseFunding({...funding,principal_units:900719925474099300})).toThrow();expect(()=>parseFunding({...funding,account_number:'forbidden'})).toThrow()})
})

 it('order-specific challenge preserves exact encoded bytes and rejects real transfers',()=>{const c={order_id:'42',nonce:'a'.repeat(43),expires_at:2000000000,signing_bytes:'ZGF0YQ',mode:'LAB_ONLY',transfer_allowed:false};expect(parseOrderChallenge(c).signing_bytes).toBe(c.signing_bytes);expect(()=>parseOrderChallenge({...c,transfer_allowed:true})).toThrow();expect(()=>parseOrderChallenge({...c,public_key:'forbidden'})).toThrow()})

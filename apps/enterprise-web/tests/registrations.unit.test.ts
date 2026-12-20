import {describe,it,expect} from 'vitest'
import {parseRegistrationPage,parseRegistrationChallenge,validRegistration} from '../src/registrations'
const item={wallet_ref:'wallet-one',asset:'USDT_TRON',case_ref:'case-one',fingerprint:'a'.repeat(64),status:'PENDING_PROOF',can_prove:true,can_review:false}
const p={items:[item],mode:'LAB_ONLY',next_after:null}
describe('registration strict laboratory boundary',()=>{
 it('parses safe metadata and rejects extra key or production mode',()=>{expect(parseRegistrationPage(p).items).toEqual([item]);expect(()=>parseRegistrationPage({...p,mode:'LIVE'})).toThrow();expect(()=>parseRegistrationPage({...p,items:[{...item,public_key:'hidden'}]})).toThrow()})
 it('rejects impossible controls and cursors',()=>{expect(()=>parseRegistrationPage({...p,items:[{...item,status:'ADMITTED_LAB'}]})).toThrow();expect(()=>parseRegistrationPage({...p,next_after:'other'})).toThrow()})
 it('permits only a public synthetic key and fixed asset',()=>{const input={wallet_ref:'wallet-one',asset:'USDT_TRON' as const,case_ref:'case-one',public_key:'a'.repeat(64)};expect(validRegistration(input)).toBe(true);expect(validRegistration({...input,public_key:'0'.repeat(64)})).toBe(false)})
 it('accepts exact registration challenge, not existing-wallet or public key disclosure',()=>{const ch={nonce:'a'.repeat(43),expires_at:2000000000,message:'DDA_LAB_NEW_WALLET_V1:synthetic',mode:'LAB_ONLY'};expect(parseRegistrationChallenge(ch).message).toBe(ch.message);expect(()=>parseRegistrationChallenge({...ch,message:'DDA_LAB_KEY_CONTROL_V1:old'})).toThrow();expect(()=>parseRegistrationChallenge({...ch,public_key:'hidden'})).toThrow()})
})

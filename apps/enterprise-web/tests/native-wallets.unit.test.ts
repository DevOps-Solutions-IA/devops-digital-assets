import {describe,it,expect} from 'vitest'
import {parseNativePage,parseNativeChallenge,validNative,normalizeNativeSignature} from '../src/native-wallets'
const item={wallet_ref:'native-one',chain_id:'eip155:11155111',address:'0x'+'a'.repeat(40),case_ref:'order-case',status:'PENDING_PROOF',can_prove:true,can_renew:false,can_reattest:false,can_review:false,can_revoke:false}
const p={items:[item],mode:'LAB_ONLY',next_after:null,real_funds:false}
describe('native wallet strict laboratory boundary',()=>{
 it('parses safe metadata and rejects extra key or production mode',()=>{expect(parseNativePage(p).items).toEqual([item]);expect(()=>parseNativePage({...p,mode:'LIVE'})).toThrow();expect(()=>parseNativePage({...p,real_funds:true})).toThrow();expect(()=>parseNativePage({...p,items:[{...item,private_key:'hidden'}]})).toThrow()})
 it('rejects impossible controls and unknown networks',()=>{expect(()=>parseNativePage({...p,items:[{...item,status:'ADMITTED_NATIVE'}]})).toThrow();expect(()=>parseNativePage({...p,items:[{...item,chain_id:'bip122:000000000019d6689c085ae165831e93'}]})).toThrow();expect(()=>parseNativePage({...p,next_after:'other'})).toThrow()})
 it('permits only public native addresses on admitted networks',()=>{const input={wallet_ref:'native-one',chain_id:'eip155:11155111' as const,address:'0x'+'a'.repeat(40),case_ref:'order-case'};expect(validNative(input)).toBe(true);expect(validNative({...input,address:'short'})).toBe(false)})
 it('accepts exact native challenge and hex signatures',()=>{const ch={nonce:'a'.repeat(43),expires_at:2000000000,message:'DevOps Digital Assets - native wallet control v1\nDomain: http://127.0.0.1:55502',mode:'LAB_ONLY',purpose:'PROOF',real_funds:false};expect(parseNativeChallenge(ch).message).toBe(ch.message);expect(()=>parseNativeChallenge({...ch,message:'DDA_LAB_KEY_CONTROL_V1:old'})).toThrow();expect(normalizeNativeSignature('0x'+'ab'.repeat(65))).toHaveLength(130);expect(normalizeNativeSignature('zz')).toBe('')})
})

import {describe,expect,it} from 'vitest'
import {catalogs,localeFromPath} from '../src/i18n'
import {isHealth} from '../src/health'
describe('catalogs',()=>{
 it('has complete parity and nonempty values',()=>{expect(Object.keys(catalogs.es).sort()).toEqual(Object.keys(catalogs.en).sort());expect(Object.values(catalogs.es).every(v=>v.trim())).toBe(true);expect(Object.values(catalogs.en).every(v=>v.trim())).toBe(true)})
 it('resolves supported locale',()=>{expect(localeFromPath('/es/design-system')).toBe('es');expect(localeFromPath('/en/design-system')).toBe('en')})
})
describe('health contract',()=>{
 it('accepts only exact local-ready state',()=>expect(isHealth({status:'ready',mode:'LAB_ONLY',real_funds:false})).toBe(true))
 it.each([null,[],{}, {status:'ready',mode:'PRODUCTION',real_funds:false},{status:'ready',mode:'LAB_ONLY',real_funds:true},{status:'alive',mode:'LAB_ONLY',real_funds:false},{status:'ready',mode:'LAB_ONLY',real_funds:false,private:'x'}])('rejects invalid response %#',v=>expect(isHealth(v)).toBe(false))
})

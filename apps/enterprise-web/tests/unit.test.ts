import {describe,expect,it} from 'vitest'
import {catalogs,localeFromPath} from '../src/i18n'
import {isHealth} from '../src/health'
import {parseSession} from '../src/identity'
describe('catalogs',()=>{
 it('has complete parity and nonempty values',()=>{expect(Object.keys(catalogs.es).sort()).toEqual(Object.keys(catalogs.en).sort());expect(Object.values(catalogs.es).every(v=>v.trim())).toBe(true);expect(Object.values(catalogs.en).every(v=>v.trim())).toBe(true)})
 it('resolves supported locale',()=>{expect(localeFromPath('/es/design-system')).toBe('es');expect(localeFromPath('/en/design-system')).toBe('en')})
})
describe('health contract',()=>{
 it('accepts only exact local-ready state',()=>expect(isHealth({status:'ready',mode:'LAB_ONLY',real_funds:false})).toBe(true))
 it.each([null,[],{}, {status:'ready',mode:'PRODUCTION',real_funds:false},{status:'ready',mode:'LAB_ONLY',real_funds:true},{status:'alive',mode:'LAB_ONLY',real_funds:false},{status:'ready',mode:'LAB_ONLY',real_funds:false,private:'x'}])('rejects invalid response %#',v=>expect(isHealth(v)).toBe(false))
})

describe('web identity contract',()=>{
 const v={tenant:'lab',role:'CLIENT_OPERATOR',mfa:false,expires_at:1700000000,client:true,admin:false}
 it('accepts server-derived exact public context',()=>expect(parseSession(v)).toEqual(v))
 it.each([null,{}, {...v,token:'private'}, {...v,admin:true}, {...v,role:'INVALID'}, {...v,expires_at:1.5},{...v,tenant:''},{...v,role:'FINANCE_OPERATOR',client:false,admin:true}])('rejects unsafe or inconsistent context %#',q=>expect(()=>parseSession(q)).toThrow())
})

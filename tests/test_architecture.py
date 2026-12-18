import json,re,unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
class ArchitectureTests(unittest.TestCase):
 def setUp(self):
  self.api=json.loads((ROOT/'contracts/openapi-v1.json').read_text())
  self.money=self.api['components']['schemas']['Money']
 def valid_money(self, value):
  return isinstance(value,dict) and set(value)==set(self.money['required']) and value['asset'] in self.money['properties']['asset']['enum'] and isinstance(value['minor_units'],str) and re.fullmatch(self.money['properties']['minor_units']['pattern'],value['minor_units']) is not None and int(value['minor_units'])<=2**64-1
 def test_valid(self): self.assertTrue(self.valid_money({'asset':'USD','minor_units':'100000000'}))
 def test_negatives(self):
  for x in [-1,1,1.5,'-1','00','1.2','18446744073709551616','']:
   self.assertFalse(self.valid_money({'asset':'USD','minor_units':x}))
  self.assertFalse(self.valid_money({'asset':'USDT','minor_units':'1'}))
  self.assertFalse(self.valid_money({'asset':'USD','minor_units':'1','tenant':'forged'}))
 def test_no_trusted_client_fields(self):
  req=self.api['components']['schemas']['QuoteRequest']
  self.assertFalse(req['additionalProperties'])
  self.assertTrue(set(req['properties']).isdisjoint({'tenant','role','commission','provider_cost','accepted_at'}))
  self.assertEqual(self.api['paths']['/v1/quotes']['post']['security'],[{'bearerAuth':[]}])
 def test_events(self):
  e=json.loads((ROOT/'contracts/events-v1.json').read_text())
  self.assertEqual(len(e['events']),len(set(e['events'])))
  self.assertIn('tenant_id',e['envelope']['required'])
  self.assertTrue(all(x.endswith('.v1') for x in e['events']))
 def test_financial_disclosure(self):
  schemas=self.api['components']['schemas']
  quote=schemas['ClientQuote']
  self.assertFalse(quote['additionalProperties'])
  self.assertEqual(set(quote['required']),{'quote_id','principal','delivery','fee','total','terms_hash','expires_at','wallet_ref','fee_bps'})
  self.assertEqual(set(quote['properties']),set(quote['required']))
  self.assertEqual(set(schemas['QuoteRequest']['properties']['target_asset']['enum']),{'USDT_TRON','USDT_ETHEREUM','USDC_ETHEREUM'})
 def test_institutional_scopes(self):
  operations={op['operationId']:op for methods in self.api['paths'].values() for op in methods.values()}
  self.assertEqual(set(operations),{'health','live','requestQuote','getQuote','acceptQuote','approveQuote','getOrder','cancelOrder','orderEvents','bankWebhook'})
  for name in set(operations)-{'health','live','bankWebhook'}:
   self.assertEqual(operations[name]['security'],[{'bearerAuth':[]}])
  for name in ('requestQuote','approveQuote'):
   self.assertIn({'name':'Idempotency-Key','in':'header','required':True,'schema':{'type':'string','pattern':'^[A-Za-z0-9_-]{1,128}$'}},operations[name]['parameters'])
  self.assertEqual(self.api['components']['securitySchemes']['bearerAuth']['bearerFormat'],'opaque session UUID')
 def test_docs(self):
  for x in ['ADR-0001.md','ER.md','THREATS.md','MONEY.md']: self.assertGreater((ROOT/'docs/architecture'/x).stat().st_size,100)
if __name__=='__main__': unittest.main()

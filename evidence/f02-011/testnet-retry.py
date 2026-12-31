from pathlib import Path
import concurrent.futures,datetime,json,urllib.request,urllib.error,ssl
# Strict allowlisted read-only public testnet metadata. No keys, accounts or funds.
targets=[
 ('Sepolia','https://rpc.sepolia.dev','eth_chainId','0xaa36a7','hex'),
 ('TRON Shasta','https://api.shasta.trongrid.io/jsonrpc','eth_chainId','0x94a9059e','hex'),
 ('TRON Nile','https://nile.trongrid.io/jsonrpc','eth_chainId','0xcd8690dc','hex'),
 ('Solana Devnet','https://api.devnet.solana.com','getGenesisHash','EtWTRABZaYq6iMfeYKouRu166VU2xqa1','prefix'),
 ('Solana Testnet','https://api.testnet.solana.com','getGenesisHash','4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z','prefix')]
class NoRedirect(urllib.request.HTTPRedirectHandler):
 def redirect_request(self,*a,**k):return None
opener=urllib.request.build_opener(urllib.request.ProxyHandler({}),NoRedirect())
def test(t):
 name,url,method,expected,kind=t
 record=dict(network=name,endpoint=url,method=method,expected=expected,observed_utc=datetime.datetime.now(datetime.timezone.utc).isoformat())
 try:
  req=urllib.request.Request(url,data=json.dumps({'jsonrpc':'2.0','id':1,'method':method,'params':[]}).encode(),headers={'Content-Type':'application/json','User-Agent':'DDA-lab-read-only/1'})
  with opener.open(req,timeout=12) as resp:
   result=json.loads(resp.read(65536));record['http_status']=resp.status
  record['result']=result
  actual=result.get('result')
  valid=result.get('id')==1 and isinstance(actual,str) and (actual.lower()==expected if kind=='hex' else actual.startswith(expected))
  record['status']='PASS_CHAIN_ID' if valid else 'FAIL_CHAIN_ID_MISMATCH_OR_RPC_ERROR'
 except urllib.error.HTTPError as e:
  record['status']='OPEN_HTTP_ERROR';record['http_status']=e.code
 except Exception as e:
  record['status']='OPEN_CONNECTION_ERROR';record['error_type']=type(e).__name__
 return record
targets=[('Sepolia fallback','https://rpc.sepolia.org','eth_chainId','0xaa36a7','hex'),('Sepolia fallback 2','https://rpc2.sepolia.org','eth_chainId','0xaa36a7','hex')]
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:results=list(pool.map(test,targets))
Path('target/f02-011-testnet-metadata-retry.json').write_text(json.dumps({'scope':'PUBLIC_TESTNET_READ_ONLY_NETWORK_IDENTITY','results':results,'real_funds':False,'wallet_account_data':False,'transaction_broadcast':False,'production':False},indent=2,sort_keys=True)+'\n')
for r in results:print(r['network'],r['status'],r.get('http_status'),r.get('result',{}).get('result'))
print('PASS',sum(r['status']=='PASS_CHAIN_ID' for r in results),'of',len(results))

"""Isolated Anvil receipt for a zero-value commitment to synthetic order terms."""
import hashlib, json, re, socket, subprocess, sys, time
from urllib.request import Request, build_opener, ProxyHandler

def run(commitment):
    if not re.fullmatch('[0-9a-f]{64}', commitment):
        raise ValueError('invalid commitment')
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0))
        port=sock.getsockname()[1]
    local=build_opener(ProxyHandler({}))
    with subprocess.Popen(['anvil','--quiet','--no-cors','--host','127.0.0.1','--port',str(port),
                           '--chain-id','31337','--mnemonic-random','12'], stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL) as node:
        def rpc(method,*args):
            if node.poll() is not None:
                raise RuntimeError('node unavailable')
            data=json.dumps(dict(jsonrpc='2.0',id=1,method=method,params=args)).encode()
            req=Request(f'http://127.0.0.1:{port}',data,{'Content-Type':'application/json'})
            with local.open(req,timeout=2) as response:
                result=json.load(response)
            if 'error' in result:
                raise RuntimeError(method)
            return result['result']
        try:
            for _ in range(50):
                try:
                    chain=rpc('eth_chainId')
                    break
                except OSError:
                    time.sleep(.05)
            else:
                raise TimeoutError('anvil startup')
            assert chain=='0x7a69' and rpc('eth_blockNumber')=='0x0'
            sender,recipient=rpc('eth_accounts')[:2]
            snapshot=rpc('evm_snapshot')
            data='0x'+hashlib.sha256(('DDA_LAB_V1:'+commitment).encode()).hexdigest()
            tx=rpc('eth_sendTransaction',{'from':sender,'to':recipient,'value':'0x0','data':data})
            # Anvil may return the transaction hash before automining is visible.
            # Poll only the same zero-value laboratory receipt; never resend.
            deadline=time.monotonic()+3
            receipt=rpc('eth_getTransactionReceipt',tx)
            while receipt is None and time.monotonic()<deadline:
                time.sleep(.05)
                receipt=rpc('eth_getTransactionReceipt',tx)
            if receipt is None: raise TimeoutError('synthetic receipt not mined')
            actual=rpc('eth_getTransactionByHash',tx)
            assert actual['input']==data and actual['value']=='0x0' and actual['to']==recipient
            assert receipt['status']=='0x1' and receipt['transactionHash']==tx
            height=int(receipt['blockNumber'],16)
            assert height==1 and int(rpc('eth_blockNumber'),16)==height
            rpc('anvil_mine','0x2')
            tip=int(rpc('eth_blockNumber'),16)
            block=rpc('eth_getBlockByNumber',hex(height),False)
            assert tip-height+1==3 and block['hash']==receipt['blockHash'] and tx in block['transactions']
            print(json.dumps(dict(block=block['hash'][2:],gas=int(receipt['gasUsed'],16),height=height,tip=tip,tx=tx)),flush=True)
            if sys.stdin.readline().strip()!='reorg': return
            assert rpc('evm_revert',snapshot)
            rpc('anvil_mine','0x3')
            assert rpc('eth_getTransactionReceipt',tx) is None
            assert rpc('eth_getBlockByNumber',hex(height),False)['hash']!=block['hash']
            print('REMOVED',flush=True)
        finally:
            node.terminate()
            try: node.wait(3)
            except subprocess.TimeoutExpired: node.kill()
if __name__=='__main__':
    if not __debug__: raise RuntimeError('assertions required')
    run(sys.argv[1])

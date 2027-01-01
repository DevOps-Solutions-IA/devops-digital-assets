from pathlib import Path
import concurrent.futures, datetime, json, urllib.request, urllib.error

# Read-only public testnet identity. No accounts, balances, keys or broadcasts.
BITCOIN = [
    (
        "Bitcoin testnet3 genesis",
        "https://blockstream.info/testnet/api/block-height/0",
        "000000000933ea01ad0ee984209779baaec3ced90fa3f408719526f8d77f4943",
        "bip122:000000000933ea01ad0ee984209779ba",
    ),
    (
        "Bitcoin signet genesis",
        "https://blockstream.info/signet/api/block-height/0",
        "00000008819873e925422c1ff0f99f7cc9bbb232af63a077a480a3633bee1ef6",
        "bip122:00000008819873e925422c1ff0f99f7c",
    ),
]
JSONRPC = [
    ("Sepolia public RPC", "https://ethereum-sepolia-rpc.publicnode.com", "eth_chainId", "0xaa36a7", "hex"),
    ("TRON Shasta", "https://api.shasta.trongrid.io/jsonrpc", "eth_chainId", "0x94a9059e", "hex"),
    ("TRON Nile", "https://nile.trongrid.io/jsonrpc", "eth_chainId", "0xcd8690dc", "hex"),
    ("Solana Devnet", "https://api.devnet.solana.com", "getGenesisHash", "EtWTRABZaYq6iMfeYKouRu166VU2xqa1", "prefix"),
    ("Solana Testnet", "https://api.testnet.solana.com", "getGenesisHash", "4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z", "prefix"),
]


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())


def fetch(url, data=None):
    headers = {"User-Agent": "DDA-lab-read-only/1"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers)
    with opener.open(req, timeout=12) as resp:
        body = resp.read(65536)
        return resp.status, body


def test_rpc(t):
    name, url, method, expected, kind = t
    record = dict(
        network=name,
        endpoint=url,
        method=method,
        expected=expected,
        observed_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
        wallet_account_data=False,
    )
    try:
        status, body = fetch(
            url,
            json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": []}).encode(),
        )
        result = json.loads(body)
        record["http_status"] = status
        record["result"] = result
        actual = result.get("result")
        valid = result.get("id") == 1 and isinstance(actual, str) and (
            actual.lower() == expected if kind == "hex" else actual.startswith(expected)
        )
        record["status"] = "PASS_CHAIN_ID" if valid else "FAIL_CHAIN_ID_MISMATCH_OR_RPC_ERROR"
    except urllib.error.HTTPError as e:
        record["status"] = "OPEN_HTTP_ERROR"
        record["http_status"] = e.code
    except Exception as e:
        record["status"] = "OPEN_CONNECTION_ERROR"
        record["error_type"] = type(e).__name__
    return record


def test_bitcoin(t):
    name, url, expected_hash, caip = t
    record = dict(
        network=name,
        endpoint=url,
        method="GET genesis hash at height 0",
        expected=expected_hash,
        caip2=caip,
        observed_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
        wallet_account_data=False,
    )
    try:
        status, body = fetch(url)
        actual = body.decode().strip()
        record["http_status"] = status
        record["result"] = actual
        valid = actual == expected_hash and actual.startswith(caip.split(":", 1)[1])
        record["status"] = "PASS_CHAIN_ID" if valid else "FAIL_CHAIN_ID_MISMATCH_OR_RPC_ERROR"
    except urllib.error.HTTPError as e:
        record["status"] = "OPEN_HTTP_ERROR"
        record["http_status"] = e.code
    except Exception as e:
        record["status"] = "OPEN_CONNECTION_ERROR"
        record["error_type"] = type(e).__name__
    return record


def test_tip(name, url):
    record = dict(
        network=name,
        endpoint=url,
        method="GET tip height",
        observed_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
        wallet_account_data=False,
        scope="PUBLIC_TESTNET_TIP_HEIGHT_ONLY",
    )
    try:
        status, body = fetch(url)
        height = int(body.decode().strip())
        record["http_status"] = status
        record["result"] = height
        record["status"] = "PASS_TIP_HEIGHT" if height > 0 else "FAIL_TIP_HEIGHT"
    except urllib.error.HTTPError as e:
        record["status"] = "OPEN_HTTP_ERROR"
        record["http_status"] = e.code
    except Exception as e:
        record["status"] = "OPEN_CONNECTION_ERROR"
        record["error_type"] = type(e).__name__
    return record


results = []
with concurrent.futures.ThreadPoolExecutor(max_workers=7) as pool:
    results.extend(pool.map(test_rpc, JSONRPC))
    results.extend(pool.map(test_bitcoin, BITCOIN))
results.append(test_tip("Bitcoin testnet3 tip", "https://blockstream.info/testnet/api/blocks/tip/height"))
results.append(test_tip("Bitcoin signet tip", "https://blockstream.info/signet/api/blocks/tip/height"))

out = {
    "scope": "PUBLIC_TESTNET_READ_ONLY_NETWORK_IDENTITY_AND_TIP",
    "native_wallet_state_check": False,
    "wallet_account_data": False,
    "balance_query": False,
    "custody": False,
    "settlement": False,
    "transaction_broadcast": False,
    "real_funds": False,
    "production": False,
    "results": results,
}
Path("evidence/f02-015/chain-state.json").write_text(json.dumps(out, indent=2, sort_keys=True) + "\n")
for r in results:
    print(r["network"], r["status"], r.get("http_status"), r.get("result") if not isinstance(r.get("result"), dict) else r.get("result", {}).get("result"))
print(
    "IDENTITY_PASS",
    sum(r["status"] == "PASS_CHAIN_ID" for r in results),
    "TIP_PASS",
    sum(r["status"] == "PASS_TIP_HEIGHT" for r in results),
)
print("native_wallet_state_check remains false: no address, UTXO, balance or contract query")

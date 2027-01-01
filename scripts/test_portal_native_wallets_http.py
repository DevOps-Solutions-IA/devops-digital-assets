#!/usr/bin/env python3
"""Real PostgreSQL native-wallet registry via BFF. Independent Foundry/Ed25519 signers. No funds."""
import base64, hashlib, json, os, subprocess, tempfile, urllib.request, urllib.error
from pathlib import Path
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
root = Path.cwd()
assert (root / "scripts/projectctl.py").is_file() and (root / "governance/PROJECT.json").is_file()
assert Path(os.environ["PGHOST"]).resolve().is_relative_to(root / "target")
url = "http://127.0.0.1:55502"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
cast = "/home/wundah/.foundry/bin/cast"
count = 0
alphabet = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"

def sql(q):
    return subprocess.check_output(["/usr/lib/postgresql/18/bin/psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1", "-c", q], text=True, timeout=8).strip()

def call(path, h=None, data=None, expected=200, origin=url, site="same-origin"):
    global count
    headers = {}
    if origin is not None:
        headers["Origin"] = origin
    if h:
        headers["Cookie"] = "dda_web=" + h * 43
    if data is not None:
        headers["Content-Type"] = "application/json"
        headers["Sec-Fetch-Site"] = site
    req = urllib.request.Request(url + "/portal-api/" + path, data=json.dumps(data).encode() if data is not None else None, headers=headers)
    try:
        response = opener.open(req, timeout=22)
    except urllib.error.HTTPError as exc:
        response = exc
    with response:
        obj = json.loads(response.read())
        status = response.status
        assert response.headers.get("Cache-Control") == "no-store"
    assert status in (expected if isinstance(expected, tuple) else (expected,)), (path, status, expected, obj.get("code"))
    count += 1
    return obj

def run_cast(*args, env=None):
    p = subprocess.run([cast, *args], capture_output=True, text=True, timeout=45, env=env)
    assert p.returncode == 0, ("cast failure", args[0], p.stderr)
    return p.stdout.strip()

def base58(data):
    n = int.from_bytes(data, "big")
    s = ""
    while n:
        n, r = divmod(n, 58)
        s = alphabet[r] + s
    return "1" * (len(data) - len(data.lstrip(b"\0"))) + s

page = "client/native-wallets?after=&limit=20"
call(page, expected=401)
call(page, "f", expected=403)
call(page, "r", expected=401)
submit = {"wallet_ref": "native-evm", "chain_id": "eip155:11155111", "address": "0x0000000000000000000000000000000000000001", "case_ref": "order-case"}
call("client/native-wallets", None, submit, expected=401)
for h in ("a", "n", "s", "t", "j"):
    call("client/native-wallets", h, submit, expected=403)
call("client/native-wallets", "o", {**submit, "chain_id": "bip122:000000000019d6689c085ae165831e93"}, expected=400)
call("client/native-wallets", "o", {**submit, "private_key": "not-a-key"}, expected=400)

with tempfile.TemporaryDirectory(prefix="dda-native-registry-", dir=root / "target") as temp:
    t = Path(temp)
    pw = t / "pw"
    password = os.urandom(24).hex()
    pw.write_text(password)
    env = {**os.environ, "CAST_PASSWORD": password}
    run_cast("wallet", "new", str(t), "dda-native-registry", env=env)
    key = t / "dda-native-registry"
    address = run_cast("wallet", "address", "--keystore", str(key), "--password-file", str(pw)).lower()
    submitted = call("client/native-wallets", "o", {**submit, "address": address})
    assert submitted["status"] == "PENDING_PROOF" and submitted["address"] == address and submitted["real_funds"] is False
    challenge = call("client/native-wallets/native-evm/challenge", "o", {})
    assert challenge["message"].startswith("DevOps Digital Assets - native wallet control v1\n")
    assert challenge["nonce"] and challenge["expires_at"] > 0
    sig = run_cast("wallet", "sign", "--keystore", str(key), "--password-file", str(pw), challenge["message"])
    assert sig.startswith("0x") and len(sig) == 132
    proof = call("client/native-wallets/native-evm/proof", "o", {"nonce": challenge["nonce"], "signature": sig[2:]})
    assert proof["status"] == "PENDING_REVIEW"
    call("client/native-wallets/native-evm/proof", "o", {"nonce": challenge["nonce"], "signature": sig[2:]}, expected=409)
    replay_challenge = call("client/native-wallets/native-evm/challenge", "o", {}, expected=409)
    del replay_challenge
    call("admin/native-wallets/native-evm/decision", "o", {"decision": "APPROVE"}, expected=403)
    decided = call("admin/native-wallets/native-evm/decision", "j", {"decision": "APPROVE"})
    assert decided["status"] == "ADMITTED_NATIVE"
    listed = call(page, "o")
    item = next(item for item in listed["items"] if item["wallet_ref"] == "native-evm")
    assert item["status"] == "ADMITTED_NATIVE" and item["can_renew"] is True and item["can_reattest"] is True and listed["real_funds"] is False
    renew = call("client/native-wallets/native-evm/renew", "o", {})
    renew_sig = run_cast("wallet", "sign", "--keystore", str(key), "--password-file", str(pw), renew["message"])
    renewed = call("client/native-wallets/native-evm/proof", "o", {"nonce": renew["nonce"], "signature": renew_sig[2:]})
    assert renewed["purpose"] == "RENEWAL"
    reattest = call("client/native-wallets/native-evm/reattest", "o", {})
    re_sig = run_cast("wallet", "sign", "--keystore", str(key), "--password-file", str(pw), reattest["message"])
    attested = call("client/native-wallets/native-evm/proof", "o", {"nonce": reattest["nonce"], "signature": re_sig[2:]})
    assert attested["purpose"] == "REATTEST"
    wrong = call("client/native-wallets", "o", {"wallet_ref": "native-wrong", "chain_id": "eip155:11155111", "address": address, "case_ref": "order-case"})
    assert wrong["status"] == "PENDING_PROOF"
    bad = call("client/native-wallets/native-wrong/challenge", "o", {})
    other = "11" * 65
    call("client/native-wallets/native-wrong/proof", "o", {"nonce": bad["nonce"], "signature": other}, expected=422)
    sol = Ed25519PrivateKey.generate()
    sol_addr = base58(sol.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw))
    call("client/native-wallets", "o", {"wallet_ref": "native-sol", "chain_id": "solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1", "address": sol_addr, "case_ref": "order-case"})
    sol_ch = call("client/native-wallets/native-sol/challenge", "o", {})
    sol_sig = sol.sign(sol_ch["message"].encode()).hex()
    sol_proof = call("client/native-wallets/native-sol/proof", "o", {"nonce": sol_ch["nonce"], "signature": sol_sig})
    assert sol_proof["status"] == "PENDING_REVIEW"
    call("admin/native-wallets/native-sol/decision", "j", {"decision": "REJECT"})
    revoked = call("admin/native-wallets/native-evm/revoke", "j", {})
    assert revoked["status"] == "REVOKED"
    call("client/native-wallets/native-evm/renew", "o", {}, expected=403)
    before = sql("SELECT count(*) FROM portal.native_historical_audit")
    listed = call("admin/native-wallets/historical-audit", "j")
    assert listed["mode"] == "LAB_ONLY" and listed["real_funds"] is False
    assert sql("SELECT count(*) FROM portal.native_historical_audit") == before
    call("admin/native-wallets/historical-audit", "o", expected=403)
    call("admin/native-wallets/historical-audit", "j", {}, origin="http://127.0.0.1:9999", expected=403)
    call("admin/native-wallets/historical-audit", "j", {}, origin=None, expected=403)
    call("admin/native-wallets/historical-audit", "j", {}, site="cross-site", expected=403)
    audit = call("admin/native-wallets/historical-audit", "j", {})
    assert audit["mode"] == "LAB_ONLY" and audit["real_funds"] is False
    assert any(item["finding"] == "NOT_NATIVE_CHAIN_PROOF" and item["source_kind"] == "U03C_LAB_ED25519" for item in audit["items"])
    kinds = {item["source_kind"] for item in audit["items"]}
    assert "NATIVE_CONTROL" in kinds
    recorded = sql("SELECT count(*) FROM portal.native_historical_audit")
    assert recorded != "0" and recorded != before
    assert call("admin/native-wallets/historical-audit", "j")["items"] == audit["items"]
    assert sql("SELECT count(*) FROM portal.native_historical_audit") == recorded
    assert call("admin/native-wallets/historical-audit", "j", {})["items"] == audit["items"]
    assert sql("SELECT count(*) FROM portal.native_historical_audit") == recorded
    import concurrent.futures
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        first, second = pool.map(lambda _: call("admin/native-wallets/historical-audit", "j", {}), range(2))
    assert first["items"] == second["items"] == audit["items"]
    assert sql("SELECT count(*) FROM portal.native_historical_audit") == recorded
    assert sql("SELECT count(*) FROM portal.native_historical_audit") == sql("SELECT count(*) FROM (SELECT DISTINCT tenant_id,source_kind,wallet_ref,finding FROM portal.native_historical_audit) q")
    assert sql("SELECT count(*) FROM portal.native_attestation") != "0"
    assert sql("SELECT count(*) FROM portal.native_reattestation") != "0"
    assert sql("SELECT bool_and(octet_length(handle_hash)=32) FROM portal.native_challenge") == "t"

    helper = root / "target/release/examples/bip322_lab"
    if not helper.is_file():
        helper = root / "target/debug/examples/bip322_lab"
    assert helper.is_file(), "bip322 laboratory signer missing"
    call("client/native-wallets", "o", {"wallet_ref": "native-btc-evm", "chain_id": "bip122:000000000933ea01ad0ee984209779ba", "address": address, "case_ref": "order-case"}, expected=400)
    call("client/native-wallets", "o", {"wallet_ref": "native-btc-unknown", "chain_id": "bip122:ffffffffffffffffffffffffffffffff", "address": "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx", "case_ref": "order-case"}, expected=400)
    signer = subprocess.Popen([str(helper), "testnet"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    assert signer.stdout is not None and signer.stdin is not None
    btc_addr = signer.stdout.readline().strip()
    assert btc_addr.startswith("tb1q") and 26 <= len(btc_addr) <= 64
    submitted_btc = call("client/native-wallets", "o", {"wallet_ref": "native-btc", "chain_id": "bip122:000000000933ea01ad0ee984209779ba", "address": btc_addr, "case_ref": "order-case"})
    assert submitted_btc["status"] == "PENDING_PROOF" and submitted_btc["address"] == btc_addr
    btc_ch = call("client/native-wallets/native-btc/challenge", "o", {})
    assert btc_ch["message"].startswith("DevOps Digital Assets - native wallet control v1\n")
    signer.stdin.write(btc_ch["message"])
    signer.stdin.close()
    btc_sig = signer.stdout.readline().strip()
    assert signer.wait(timeout=20) == 0 and btc_sig.startswith("smp")
    btc_proof = call("client/native-wallets/native-btc/proof", "o", {"nonce": btc_ch["nonce"], "signature": btc_sig})
    assert btc_proof["status"] == "PENDING_REVIEW"
    call("client/native-wallets/native-btc/proof", "o", {"nonce": btc_ch["nonce"], "signature": btc_sig}, expected=409)
    decided_btc = call("admin/native-wallets/native-btc/decision", "j", {"decision": "APPROVE"})
    assert decided_btc["status"] == "ADMITTED_NATIVE"
    wrong = subprocess.Popen([str(helper), "testnet"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    assert wrong.stdout is not None and wrong.stdin is not None
    wrong_addr = wrong.stdout.readline().strip()
    call("client/native-wallets", "o", {"wallet_ref": "native-btc-wrong", "chain_id": "bip122:000000000019d6689c085ae165831e93", "address": wrong_addr, "case_ref": "order-case"}, expected=400)
    wrong.stdin.write("unused")
    wrong.stdin.close()
    wrong.wait(timeout=20)

print("PASS native durable registry HTTP responses:", count)
print("Server nonce, one-time consumption, renewal, re-attestation, distinct review, revocation, historical audit and BIP-322 testnet proof recorded.")
print("Wallet app and physical keys remain OPEN. No funds.")

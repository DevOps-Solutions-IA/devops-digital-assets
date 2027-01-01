# U03 fail-closed gate inventory (F02-015)

This inventory is diagnostic only. No `close-u03` command exists. Ordinary `projectctl record` cannot set `DOMAIN_LOCAL_PASS`. U03 remains `PARTIAL_LOCAL_PASS`.

| Criterion | Status | Evidence |
|---|---|---|
| Native EVM/TRON/Solana registry HTTP | PASS retained / re-run | native-http.log, native-browser-bip322.log |
| BIP-322 fail-closed protocol verification | LOCAL LAB CANDIDATE | rust-unit.log, native HTTP/Chromium, 0030 |
| Official BIP-322 vectors | PASS | rust-unit.log |
| Disposable protocol-valid Bitcoin keys | PASS | rust-unit.log, HTTP, Chromium |
| Unknown Bitcoin network fail-closed | PASS | unit, SQL, HTTP 400 |
| EVM address not treated as Bitcoin | PASS | unit, HTTP 400 |
| Expand-only migration 0030; 0001-0029 unchanged | PASS | git diff empty for historical migrations |
| R01 persist-first vs KYB-first distinguishable | PASS local | sql-gates-second.log xmin oracle + forced KYB-first |
| Public testnet chain identity / tip | PASS identity/tip only | chain-state.json |
| Native wallet account/UTXO/balance state | OPEN | native_wallet_state_check=false |
| Actual owner wallet-app signature | OPEN | owner interaction required; no seeds requested |
| Physical / hardware key | OPEN | owner hardware required |
| Contract wallets / EIP-1271 | OPEN | not in this slice |
| Dedicated close-u03 gate | ABSENT | cannot close U03 |
| U04-U07 | NOT_STARTED | not started |
| F02 | IN_PROGRESS | not closed |

Fail-closed rule: any remaining OPEN mandatory D011 residual keeps U03 PARTIAL. This candidate does not certify U03.

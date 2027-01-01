# F02-015 test matrix

| Command | Result | Log |
|---|---|---|
| `cargo fmt --check` first | FAIL formatting | logs/fmt-first.log |
| `cargo fmt --check` | PASS | logs/fmt.log |
| `cargo test --offline --lib adapters::native_wallet` first | PASS 7 | logs/native-unit-first.log |
| `cargo test --offline --lib` | PASS 82 | logs/rust-unit.log |
| `cargo clippy --offline --all-targets -- -D warnings` | PASS | logs/clippy.log |
| `cargo build --offline --release --bins --examples` | PASS | logs/release-build.log |
| `apps/enterprise-web` typecheck/lint/unit/build | PASS | logs/frontend-*.log |
| `vitest run tests/*.unit.test.ts tests/unit.test.ts` | PASS 43 | logs/frontend-unit-all.log |
| unrestricted `vitest run` | FAIL harness picked Playwright specs | logs/frontend-vitest-all.log |
| `scripts/test_portal_final_sql.sh` first | FAIL unauthenticated | logs/sql-gates-first.log |
| `scripts/test_portal_final_sql.sh` | PASS R01-R04 + BIP-322 SQL | logs/sql-gates-second.log |
| `scripts/test_portal_native_wallets.sh` | PASS 50 native HTTP | logs/native-http.log |
| `scripts/test_portal_native_wallets.sh --browser` | PASS EVM Chromium | logs/native-browser.log |
| same with Bitcoin Chromium | PASS 2 native + 3 portal | logs/native-browser-bip322.log |
| public testnet identity/tip | PASS 7 identity + 2 tip | logs/chain-state.log |
| dependency checksum/OSV | PASS 152 / 0 findings | logs/dependency-audit.log |

First failures retained. Wallet app and physical key not simulated.

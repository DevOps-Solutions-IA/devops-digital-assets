# Test matrix — DDA-F02-FINAL-CLOSURE-001

| Command | Result | Log |
|---|---|---|
| `python3 scripts/projectctl.py verify` | PASS journal 48 at start; 49 after F02-013 | start verify |
| baseline defect repro isolated PostgreSQL 18 | R01 persist after adverse; R02 persist after REJECT; R04 GET mutated 0→3 | baseline-repro.log |
| `scripts/test_portal_final_sql.sh` | PASS R01–R04 SQL + concurrency sequential fail-closed | sql-gates.log |
| `scripts/test_portal_native_wallets.sh` HTTP + SQL | PASS 42 native HTTP responses; SQL gates after HTTP | native-http.log / native-http-rewire.log |
| `scripts/test_portal_native_wallets.sh --browser` | PASS native Chromium + portal regression | native-browser.log / u03e-native-browser.log |
| `scripts/test_portal_u03d.sh --http` | PASS documents/history HTTP | u03d-http.log |
| `scripts/test_portal_u03d.sh --browser` | PASS 2 Chromium tests | u03d-browser.log |
| `scripts/test_portal_u03a.sh --portal-only` | PASS | u03a-regression.log |
| `scripts/test_portal_u03b.sh` | PASS | u03b-regression.log |
| `scripts/test_portal_u03c.sh` | PASS | u03c-regression.log |
| `scripts/test_portal_u03c_registration.sh` | PASS | u03c-reg-regression.log / u03e-reg-registration.log |
| `scripts/test_portal_u03c_order.sh` | PASS | u03c-order-regression.log |
| `python3 scripts/check_portal_contracts.py` | PASS 34 paths | executed |
| `cargo clippy --locked --offline --all-targets -- -D warnings` | PASS | clippy.log |
| `cargo test --bin frontend_identity` | 3 passed | frontend-identity-unit.log |
| `python3 -m unittest discover -s tests -v` | 69 OK | governance-tests.log |
| vitest documents + native unit | 7 passed | local |
| `scripts/test_portal_u03e.sh` SQL | PASS authentic documents + portal fixtures | u03e-sql.log |
| `scripts/test_portal_u03e.sh --http` | PASS 21 HTTP calls | u03e-http.log |
| `scripts/test_portal_u03e.sh --browser` | PASS 3 Chromium tests | u03e-browser.log |
| `scripts/test_portal_native_wallets.sh` HTTP after fixture change | PASS | u03e-reg-native-http.log |

First failures retained: sql-gates-first-failure.log through sql-gates-eighth-failure.log; baseline-repro-first-failure.log; release-build-first-failure.txt; u03e-sql-first/second/third-failure.log; u03e-http-first-failure.log; u03e-browser-first/second/third-failure.log.

Wallet app, BIP-322, chain-state, physical key OPEN. U03 not closed. U04–U07 not started.

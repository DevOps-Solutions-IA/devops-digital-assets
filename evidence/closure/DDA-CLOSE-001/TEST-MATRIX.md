# DDA-CLOSE-001 test matrix

HEAD: `79dea44ba5a3f2587f32f103f14f99d8bce04f23` (unchanged; no commit).
Date: 2026-12-31. Laboratory only. No real funds.

Unexecuted tests are not recorded as PASS. Failures are retained.

| ID | Command | Result | Evidence |
|---|---|---|---|
| GOV-VERIFY | `python3 scripts/projectctl.py verify` | PASS (47 events, 60 historical artifacts) | `logs/projectctl-verify.json` |
| GOV-RESUME | `python3 scripts/projectctl.py resume` | PASS, dirty true, F02 IN_PROGRESS | `logs/projectctl-resume.json` |
| INV-HOST | `python3 scripts/security_inventory.py` (host interpreter) | FAIL AttributeError after Rust 139 | `logs/security-inventory.log` |
| INV-VENV | admitted venv `python3 scripts/security_inventory.py --output evidence/closure/DDA-CLOSE-001/inventories/sbom.cdx.json` | PASS 139 rust, 40 OIDC, 29 python, 208 SBOM | `logs/security-inventory-venv.log` |
| FMT | `cargo fmt --check` | PASS | `logs/cargo-fmt.log`, `logs/cargo-fmt-native.log` |
| CLIPPY | `cargo clippy --locked --offline --all-targets -- -D warnings` | PASS | `logs/cargo-clippy.log`, `logs/cargo-clippy-native.log` |
| UNIT | `cargo test --locked --offline` | PASS 80 unit + 3; PG integration ignored | `logs/cargo-test-native.log` |
| BUILD | `cargo build --release --locked --offline --bins --examples` | PASS | `logs/cargo-build-native.log` |
| U02 | `scripts/test_frontend_u02.sh` | PASS identity 6/6, visual 7/7, outage 1/1 | `logs/test-frontend-u02.log` |
| U02-NATIVE | `scripts/test_frontend_u02.sh` after native BFF/API | PASS identity 6/6, visual 7/7, outage 1/1 | `logs/test-frontend-u02-after-native.log` |
| U03A-BR | `scripts/test_portal_u03a.sh --browser` | PASS U01 7, U02 6, portal 3, outage 1 | `logs/test-portal-u03a-browser.log` |
| U03A-BR-NATIVE | same after native BFF/API | PASS same counts | `logs/test-portal-u03a-browser-after-native.log` |
| U03B-1 | `scripts/test_portal_u03b.sh` | FAIL portal.spec 2/3, Sign out race / 409 LOGOUT_FIRST | `logs/test-portal-u03b.log` |
| U03B-2 | `scripts/test_portal_u03b.sh` after logout wait | PASS portal 3, quotes 3, quote outage 1 | `logs/test-portal-u03b-rerun.log` |
| U03B-NATIVE | same after native BFF/API | PASS portal 3, quotes 3, quote outage 1 | `logs/test-portal-u03b-after-native.log` |
| U01 | `scripts/test_frontend_u01.sh` | PASS visual 7/7, outage 1/1 | `logs/test-frontend-u01.log` |
| PG | `scripts/test_postgres_lab.sh` | PASS | `logs/test-postgres-lab.log` |
| PG-TMP | same from CWD `/tmp` | PASS path independence | `logs/test-postgres-lab-from-tmp.log` |
| OIDC | `scripts/test_oidc_http.sh` | PASS | `logs/test-oidc-http.log` |
| U03C-HTTP | `scripts/test_portal_u03c.sh` | PASS HTTP 49 | `logs/test-portal-u03c-http.log` |
| U03C-BR | `scripts/test_portal_u03c.sh --browser` | PASS wallets 2, portal 3, quotes 3, wallet outage 1 | `logs/test-portal-u03c-browser.log` |
| U03C-ORD-HTTP | `scripts/test_portal_u03c_order.sh` | PASS HTTP 38 | `logs/test-portal-u03c-order-http.log` |
| U03C-ORD-BR | order `--browser` | PASS | `logs/test-portal-u03c-order-browser.log` |
| U03C-REG-HTTP | registration HTTP | PASS HTTP 60 | `logs/test-portal-u03c-registration-http.log` |
| U03C-REG-BR-1 | registration `--browser` | FAIL quote-options 429 | `logs/test-portal-u03c-registration-browser.log` |
| U03C-REG-BR-2 | registration `--browser` after 429 poll | PASS 1/1 | `logs/test-portal-u03c-registration-browser-rerun.log` |
| NATIVE-INTEROP | `scripts/test_native_wallet_interoperability.py` | PASS 131 | `logs/test-native-interop.log` |
| NATIVE-HTTP-1 | `scripts/test_portal_native_wallets.sh` | FAIL native challenge 503 | `logs/test-portal-native-wallets.log` |
| NATIVE-HTTP-2 | same after `native_issue` context fields aligned | PASS U03C HTTP 49 then native HTTP 33 | `logs/test-portal-native-wallets-rerun.log` |
| U03C-BR after native | not executed | NOT_RUN | — |
| U03C registration/order browser after native | not executed | NOT_RUN | — |
| Native portal UI | not implemented | OPEN | — |
| Wallet app / BIP-322 / chain-state / physical key | not executed | OPEN | — |
| U04 U05 U06 U07 | not started | NOT_STARTED | — |
| F03 F04 main funds production external cert | blocked by governance | BLOCKED / NO-GO | ACTUAL.json unchanged |

# DDA-RECONCILE-002 test matrix

Laboratory only. LAB_ONLY. NO_GO_REAL_FUNDS.
Published baseline before this pack: `408727cf8e9a5317b4b5818a1181d69b3486a0d7`.
Failures retained. Unexecuted tests are not PASS.
Original revalidation HEAD: `408727c` plus uncommitted rustfmt/gitignore after FMT-2.
Heavy tests were not rerun after pack completion (disk ~3.7G free).

| ID | Command | Result | Evidence |
|---|---|---|---|
| GOV | `python3 scripts/projectctl.py verify` | PASS — 47 events, head `ee964ca9…` | `logs/projectctl-verify.log` |
| FMT-1 | `cargo fmt --check` on published HEAD | FAIL — rustfmt drift in `src/bin/frontend_identity.rs` | `logs/cargo-fmt.log` |
| FMT-2 | `cargo fmt --check` after local rustfmt | PASS | `logs/cargo-fmt-rerun.log` |
| CLIPPY | `cargo clippy --locked --offline --all-targets -- -D warnings` | PASS | `logs/cargo-clippy.log` |
| UNIT | `cargo test --locked --offline` | PASS — 80 + 3; PG ignored | `logs/cargo-test.log` |
| FE-TYPE | `npm run typecheck` | PASS | `logs/frontend-typecheck.log` |
| FE-LINT | `npm run lint` | PASS | `logs/frontend-lint.log` |
| FE-UNIT-DEFAULT | `npm test -- --run` | PASS — 19 | `logs/frontend-unit.log` |
| FE-UNIT-ALL | vitest 7 unit files | PASS — 43 | `logs/frontend-unit-all.log` |
| FE-BUILD | `npm run build` | PASS | `logs/frontend-build.log` |
| SBOM | admitted venv `scripts/security_inventory.py` | PASS — 139 / 208 | `logs/security-inventory-venv.log` |
| PY | `python3 -m unittest discover -s tests` | PASS — 69 | `logs/python-unittest.log` |
| U02 | `scripts/test_frontend_u02.sh` | PASS — identity 6/6, visual 7/7, outage 1/1 | `logs/u02.log` |
| NATIVE-HTTP | `scripts/test_portal_native_wallets.sh` | PASS — HTTP 49 + native 33 | `logs/native-http.log` |
| NATIVE-BR | `scripts/test_portal_native_wallets.sh --browser` | PASS — native 1/1, portal 3/3 | `logs/native-browser.log` |
| U03D-HTTP | `scripts/test_portal_u03d.sh --http` | PASS | `logs/u03d-http.log` |
| U03D-BR | `scripts/test_portal_u03d.sh --browser` | PASS — 2/2 | `logs/u03d-browser.log` |
| AUDIT | command JSON SHA-256 and exit vs logs | PASS | `COMMAND-AUDIT.json` |
| FMT-NOW | `cargo fmt --check` on current dirty tree | PASS | `logs/cargo-fmt-current.log` |
| GOV-NOW | `python3 scripts/projectctl.py verify` | PASS — sequence 47 | `logs/projectctl-verify-now.log` |
| REVIEW-1 | separate read-only reviewer | FAIL retained | `review-1.json` |
| REVIEW-2 | separate read-only reviewer-2 | PASS local pack only; not F02 close | `review-2.json` |
| U03E / U04–U07 | not executed | OPEN / NOT_STARTED | — |
| Wallet app / BIP-322 / chain / physical key | not executed | OPEN | — |
| F00 remote publication | not executed | NO-GO under current `publication.ref` | `preserve/f00-divergence.txt` |

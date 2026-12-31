# DDA-CLOSE-002 test matrix

Laboratory only. Failures retained.

| ID | Command | Result | Evidence |
|---|---|---|---|
| FE-TYPE | `npm run typecheck` | PASS | `logs/frontend-typecheck.log` |
| FE-LINT | `npm run lint` | PASS | `logs/frontend-lint.log` |
| FE-UNIT | vitest 6 files | PASS 40 | `logs/frontend-unit.log` |
| FE-BUILD | `npm run build` | PASS | `logs/frontend-build.log` |
| NATIVE-BR-1 | `scripts/test_portal_native_wallets.sh --browser` | FAIL innerText collapsed challenge newlines | `logs/test-portal-native-wallets-browser.log` |
| NATIVE-BR-2 | same after exact message display | PASS HTTP 33 + native browser 1/1 + portal 3/3 | `logs/test-portal-native-wallets-browser-rerun.log` |
| U02 | `scripts/test_frontend_u02.sh` | PASS 6/6, 7/7, 1/1 | `logs/test-frontend-u02.log` |
| U03A-BR | `scripts/test_portal_u03a.sh --browser` | PASS | `logs/test-portal-u03a-browser.log` |
| U03B | `scripts/test_portal_u03b.sh` | PASS | `logs/test-portal-u03b.log` |
| U03C-REG-BR | `scripts/test_portal_u03c_registration.sh --browser` | PASS | `logs/test-portal-u03c-registration-browser.log` |
| INV | admitted venv `scripts/security_inventory.py` | PASS 139 / 208 SBOM | `logs/security-inventory-venv.log` |
| Wallet app / BIP-322 / chain / physical key | not executed | OPEN | — |
| U04–U07 | not started | NOT_STARTED | — |

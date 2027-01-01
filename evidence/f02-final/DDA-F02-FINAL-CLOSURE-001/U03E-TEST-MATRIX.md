# U03E test matrix

| Command | Result | Log |
|---|---|---|
| `scripts/test_portal_u03e.sh` | PASS SQL | u03e-sql.log |
| `scripts/test_portal_u03e.sh --http` | PASS 21 calls | u03e-http.log |
| `scripts/test_portal_u03e.sh --browser` | PASS 3 Chromium | u03e-browser.log |
| `scripts/test_portal_u03c_registration.sh` | PASS after fixture bind | u03e-reg-registration.log |
| `scripts/test_portal_native_wallets.sh` | PASS HTTP | u03e-reg-native-http.log |
| `scripts/test_portal_native_wallets.sh --browser` | PASS Foundry/OIDC Chromium | u03e-native-browser.log |

First failures retained: u03e-sql-first-failure.log, u03e-sql-second-failure.log, u03e-sql-third-failure.log, u03e-http-first-failure.log, u03e-browser-first-failure.log, u03e-browser-second-failure.log, u03e-browser-third-failure.log.

# DDA-CLOSE-003 test matrix

Laboratory only. LAB_ONLY. NO_GO_REAL_FUNDS. Failures retained.

Baseline SHA: `9f5b10e7bad70adc420736c36f8bae5015c8c671` on `phase/f02-enterprise-frontend`.
Work is local and unpublished. F02 remains IN_PROGRESS. U03 remains PARTIAL.

| ID | Command | Result | Notes |
|---|---|---|---|
| GOV | `python3 scripts/projectctl.py verify` / `resume` | PASS | journal sequence 47, head `ee964ca9…` |
| FE-TYPE | `npm run typecheck` | PASS | |
| FE-LINT | `npm run lint` | PASS | |
| FE-UNIT | vitest 7 files | PASS 43 | includes `documents.unit.test.ts` |
| FE-BUILD | `npm run build` | PASS | |
| RUST-UNIT | `cargo test --locked --offline --bin frontend_identity` | PASS 3 | |
| RUST-CLIPPY | `cargo clippy --locked --offline --bin frontend_identity -- -D warnings` | PASS | |
| U03D-SQL-1 | `scripts/test_portal_u03d.sh` | FAIL | `institutional_fixture.sql` reinserted existing `lab-wallet` after authentic settlement |
| U03D-SQL-2 | same after `portal_u03d_institutional.sql` | FAIL | assert compared text cursor to jsonb empty array |
| U03D-SQL-3 | same after jsonb comparison | PASS | real `settlement_flow` + `lifecycle_integrated` invoice/credit |
| U03D-HTTP | `scripts/test_portal_u03d.sh --http` | PASS | BFF over reconciled documents |
| U03D-BR-1 | `scripts/test_portal_u03d.sh --browser` | FAIL | expected `3.990,00 USD`; actual `formatMoney` emits `3990,00 USD` | `logs/u03d-browser-first-failure/` |
| U03D-BR-2 | same after exact displayed IVA | PASS 2/2 | `logs/u03d-browser-pass.log` |
| U03A-REG | `scripts/test_portal_u03a.sh --portal-only` | PASS 3/3 + outage 1/1 | empty document projection, no fabricated invoices |
| U03B-REG | `scripts/test_portal_u03b.sh --backend-only` | PASS | quotes HTTP after 0027 |
| U03E / U04–U07 | not executed | OPEN | plan: no U04 until U03 closure |
| Independent review | not executed | OPEN | author self-check only |
| Wallet app / BIP-322 / chain / physical key | not executed | OPEN | no bitcoin crate |
| F03 / F04 / main / funds / production | blocked | NO-GO | |

Authentic inputs: isolated PostgreSQL 18, real settlement/lifecycle tests, OIDC laboratory issuer, BFF, Vite preview, Playwright Chromium.
Synthetic portal snapshots remain non-invoices; empty document pages are asserted, not treated as issued invoices.

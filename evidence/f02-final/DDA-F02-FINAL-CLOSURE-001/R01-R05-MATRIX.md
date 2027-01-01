# R01–R05 matrix — DDA-F02-FINAL-CLOSURE-001

Baseline: `81622408f15793150accc69b3757dd20c5a5bba6`. Historical migrations 0026/0027 unchanged. Fixes in expand-only 0028/0029.

| ID | Defect | Fix | Evidence |
|---|---|---|---|
| R01 | `native_verify_context` / `native_attest` did not re-check KYB before persist | `portal.native_persist_guard` re-evaluates current KYB, session, membership immediately before INSERT | baseline-repro.log; portal_final_r01_r04.sql PASS adverse/expired/invalidated review/permission/session; concurrency SQL |
| R02 | Persist ignored REJECTED/status after challenge | Guard requires current `native_status` to authorize PROOF/RENEWAL/REATTEST; validation+persist in same functions | SQL PASS reject/revoke/expired/replay/dual-session/renewal outside allowed |
| R03 | `order_history` read raw `statement_line` | 0029 joins `effective_statement`; client sees effective units plus original trace | portal_final_r03.sql PASS; U03D HTTP/browser PASS |
| R04 | GET historical-audit INSERTed; concurrent GET duplicated | GET is STABLE read-only; POST CSRF records with unique index + advisory lock | baseline GET mutated 0→3 with duplicate native rows; after fix GET count unchanged; POST idempotent; concurrent POST unique |
| R05 | Thin/missing portal contracts | Complete native + documents contracts and portal OpenAPI; `scripts/check_portal_contracts.py` | PASS 34 paths |

Residuals: wallet app, BIP-322, on-chain state, physical key remain OPEN. U03 stays PARTIAL_LOCAL_PASS.

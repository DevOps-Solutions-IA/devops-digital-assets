# F01-015 — B19 Backend Acceptance (technical candidate)
- Baseline F01-014-PUBLISHED `df51de915832172c93481e0910905815731aa52a`; V3 verified 21 events and 60 historical seals. Initial clean check occurred before creating the evidence directory; baseline.txt shows the new evidence directory only. No prior evidence changed.
- LAB_ONLY, no funds, no production, no external providers, no F02 or main integration. PostgreSQL 18.4 real, isolated peer-only sockets; OIDC independent real loopback issuer, browser possession + password, Anvil zero-value local commitments, synthetic fiat/provider observations. No new dependencies; 102 Rust, 40 Node OIDC, 29 isolated Python tool packages. Existing checked 171-component SBOM byte-identical. Same day B18 OSV response is inherited, not a newly issued assessment.
- Full Rust unit: 74; Python governance: 38; all nine distinct previously ignored Rust integration targets exercised through actual fixture runners; all twelve shell wrappers, plus asymmetric signature verifier. Full finance fixture with 19 migrations and institution/observability/recovery fixture with 19 migrations; both independent isolated labs; not a single combined HTTP-to-settlement transaction. Release worker digest identical to prior B18 build, rebuilt with cargo build --release --locked --offline. Clippy/fmt/OpenAPI/architecture/governance all exit 0.
- Every runner's full output and status in regression-exits.txt. Initial workload attempt (exit 101) erroneously asked an operator to read an approver-only order; HTTP 403 confirmed existing RBAC. Corrected scenario to read the operator's own quote and assert explicit order denial, not permission change; final attempt exit 0. No runtime production code, migration, or lock changed. All attempts preserved.
- R001/R002 monetary and cross-tenant risk mitigated in synthetic scope by exact balanced ledger, idempotency, transactional outbox, distinct approvals, role and signature negatives, not certified closed for production. R003 disk pressure persists, no deletion. R004 external provider/legal eligibility remains critical externally, real funds NO-GO. R005 isolated backup verified, no off-host redundancy or external security certification.
- Proposed lab-only budgets: nearest-rank p95 liveness ≤250ms; readiness/authenticated/negative and signed bank replay ≤1000ms; all responses must match expected outcome, including negative cases; RPO 0 confirmed rows lost; verified restore ≤10s; isolated crash restart ≤5s. Samples not production SLA, no capacity claim beyond four simultaneous clients, gateway bound separately eight, no sustained production traffic. RPO refers to that tested quiescent physical backup and crash recovery, not backup interval or host loss. Owner ratification tracked separately; no release authorization implied.
- Measurement verifier: `python3 scripts/verify_backend_acceptance.py --evidence evidence/f01-015` (recomputes sample count, nearest-rank p95, pass thresholds, recovery facts, raw evidence SHA). Output measurement-verification.txt, no owner ratification or independent certification inferred.

## Matrix all local contracts, latest and prior exact evidence
| Contract | Substantive regression / proof |
|---|---|
| B01 Architecture | python.txt, governance.txt, openapi.txt, toolchain.txt, inventory.txt, prior ADRs |
| B02 Identity | oidc_http.txt, oidc_binding.txt, oidc_signatures.txt; institutional-current-attempt2.txt MFA and revocation |
| B03 Money | rust.txt checked exact arithmetic, monetary tests and financial-current-attempt1.txt |
| B04 Ledger | postgres_lab.txt, postgres_residual.txt, rust_postgres.txt, financial-current-attempt1.txt, actual concurrent crash recovery |
| B05 Compliance | compliance_intent.txt, financial-current-attempt1.txt and binding/reviewer expiry waits |
| B06 Wallets | settlement.txt, financial-current-attempt1.txt, client proof/replay |
| B07 Fiat gateway | settlement.txt; signed actual synthetic webhook; bank statements and reversal |
| B08 RFQ | rust.txt, order_approval.txt, financial-current-attempt1.txt, institutional-current-attempt2.txt |
| B09 Routing/risk | rust.txt, policy_registry.txt, financial audit original replay and no uncertain retry |
| B10 Pricing | rust.txt, model/refit, immutable quote digest and durable route evidence |
| B11 Orders | order_approval.txt, financial-current-attempt1.txt, institutional-current-attempt2.txt |
| B12 Settlement | settlement.txt and latest schema Anvil zero-value, replaced receipt, finality, exceptions |
| B13 Reconciliation | lifecycle_integrated.txt, financial-current-attempt1.txt: distinct feeds, deviations, dual approved compensation |
| B14 Accounting/fiscal | policy_registry.txt and latest financial exact tax, immutable invoice/credit, scoped policy and missing policy rollback |
| B15 Intelligence | policy_registry.txt, model refit, holdout, valid stored model and malformed later model rejected for new RFQ |
| B16 API | actual ten OpenAPI operations and SDK, real OIDC, auth boundaries, quota, replay and webhook signature |
| B17 Observability | actual correlated sanitized spans, 8-slot saturation, liveness/readiness outage, durable lock errors/recovery |
| B18 Security/recovery | inventory, original SBOM and B18 advisories; latest physical backup/verify/restore, actual crash, ledger/outbox concurrency |
| B19 Acceptance | complete regressions + latest financial E2E + institutional E2E + bounded load and recovery; measurement-verification.txt; owner ratification and separate identified review not inferred |

## Reproduce
In /home/wundah/devops-digital-assets, set CARGO_HOME to target/admission-f01-003/cargo-home and prepend target/admission-f01-014/validator-venv/bin to PATH. Run cargo test --locked --offline, python3 -m unittest discover -s tests -p 'test_*.py', all scripts/test_*.sh sequentially on reserved laboratory sockets, python3 scripts/test_oidc_signatures.py, DDA_B19_FULL_SCHEMA=1 bash scripts/test_financial_closure.sh, DDA_B19_ACCEPTANCE=1 DDA_B18_RECOVERY=1 bash scripts/test_institutional_api.sh (release worker built before launch), then fmt, clippy, release, governance, OpenAPI, security inventory and measurement verifier. Existing B18 migration upgrade proof and independently isolated backup are reused; no unneeded duplication of historical cluster. All local-only, no claim of external signoff.

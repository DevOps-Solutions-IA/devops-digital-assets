# Threat model / STRIDE
| Threat | Mitigation | Verification contract |
|---|---|---|
| Forged identity/session | OIDC issuer/audience/expiry, MFA, revocation | B02 |
| Cross-tenant reads/writes | Composite keys, authenticated membership, least privilege | B02/B04/B16 |
| Amount overflow or currency confusion | Integer minor units, network identity, checked arithmetic | B03 |
| Duplicate/mutated journal | Idempotency, transaction, append-only, compensation | B04 |
| Sanctions/beneficiary bypass | Fail closed, review and audit | B05 |
| Wallet substitution | Ownership, network, binding and client authorization | B06/B12 |
| Forged webhook/replay | Authenticated event, dedupe and reconciliation | B07 |
| Stale liquidity/depeg | Expiration, limits, cost and risk validation | B08/B09 |
| Hidden fees or changed accepted quote | Explicit remuneration, immutable acceptance | B10/B11 |
| Duplicate settlement on timeout | Intent, durable state, no blind retry | B11/B12 |
| Incorrect accounting/tax | Triple reconciliation and versioned policy | B13/B14 |
| Secret or internal pricing leakage | Server projections, scoped access, redacted logs | B16/B17/B18 |
| Data loss/DoS | bounded requests, recovery, measured restore | B18/B19 |
Residual: all external and production risks remain unaccepted. This is a design baseline, not a completed security audit.

## B18 local security review
| Threat / trust boundary | Implemented control and negative evidence | Remaining boundary |
|---|---|---|
| Poisoned dependencies / advisory exposure | SHA-256 Rust crates, SHA-512 npm tarballs and exact installed archive files; original and installed Python wheel RECORD, locked provenance, SBOM and fresh OSV query of 171 package/version coordinates. Initial vulnerable host tooling remains installed but affected runners use isolated patched tools. | Advisory coverage is point-in-time; host/OS/Chromium and independent production supply-chain certification not implied. B19 must use admitted tool interpreter. |
| Secret disclosure via environment, argv, logs or unsafe path | per-run private key file, bounded parse, three distinct values; private 0700 directory and 0600 file boundary, hardlink/symlink/file/duplicate/reused/all-zero negatives; worker allowlist, OIDC process allowlist, private PKCE stdin; old webhook tag denied under synthetic replacement, changed signature cannot rewrite historical record. | Same Unix account is trusted; production secret storage, HSM, coordinated versioned rotation and process isolation deferred. No host credentials inspected. |
| Slow request / resource exhaustion | 8 slots, bounded frame/body, absolute 5-second HTTP framing deadline; loopback saturation and slow-request recovery proven. OIDC timeouts/size limits, expired-challenge purge, duplicate form rejection and real PKCE/MFA regression. | B19 sustained load/SLO; no public listener. |
| Permission drift / tenant escape | live catalog checks of lab privileges, PUBLIC ACLs, SECURITY DEFINER owner/search_path, direct SQL cross-tenant and role escalation negatives before/after restore. | Role peer mapping binds lab owner OS UID only, no production principal mapping. |
| Corrupt backup / partial financial write | live pg_basebackup with WAL, verification SHA256 manifest, restore independently, full DB/globals hash comparison, concurrent ledger idempotency; immediate stop during open transaction on copy rolls back uncommitted changes and preserves committed ledger/outbox. | Actual tested dataset only, no off-host DR or availability guarantee. |
| Real financial/provider or legal authority | unchanged LAB_ONLY, no provider activation, funds NO-GO. | F03/F04 and independent external approval remain blocked. |

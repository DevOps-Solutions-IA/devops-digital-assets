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

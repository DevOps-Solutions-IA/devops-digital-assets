# Engineering standard
## Architecture
Rust modular monolith, explicit ports/adapters, no framework dependencies in domain; PostgreSQL authoritative, transactional outbox, versioned OpenAPI/events. ADR before changing module boundaries, database engine, identity, monetary representation, provider contracts or introducing distributed services. Preserve backward compatibility or version explicitly.
## Correctness
Checked minor-unit integers, exact rational FX, currency/network identifier, explicit rounding. No floats in monetary paths. Validate bounds at every trust boundary. Double-entry by asset; immutable journals and compensating entries. Atomic order/ledger/outbox; scoped idempotency; transaction isolation and concurrency tests. No money on uncertain provider result. Distinguish principal/commission/cost/own assets.
## Code
Rust fmt, clippy -D warnings, tests; no unsafe without approved exception, no unwrap/expect/panic in operational error paths, no swallowed errors. Use small cohesive modules, typed errors, bounded inputs, timeout/retry with reconciliation. TS strict, no any escape without ADR, SDK generated, no client-side monetary authority. No dead code, placeholder success, bypass or duplicated domain rules. Document public contracts.
## Database
Composite tenant keys and foreign keys, least privilege runtime role, RLS or justified equivalent, no app-owner grants, append-only history, expand/contract migrations with restore/upgrade proof. Real isolated PostgreSQL tests, no emulator acceptance. Index plans measured, query limits and lock behavior tested.
## Verification
Unit, negative, property, integration, contract, concurrency, E2E, security and recovery. Record actual commands and status; no cherry-picking or deleting failed evidence. Treat simulator tests as local only. Performance budgets and RPO/RTO measured and agreed before closure. Require independent review for critical release; not implied by local tests.
## Dependencies
Pin lockfile, check provenance, license, maintenance, vulnerability reports, compatibility and deterministic offline builds where feasible. No version upgrade solely for novelty. New library requires purpose and removal plan. No paid APIs or network changes without authorization.

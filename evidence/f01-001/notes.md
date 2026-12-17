# F01-001 limitations and preserved observations
- F00 manifest 31/31 verified before branch opening.
- Initial optional jsonschema import was unavailable (ModuleNotFoundError); no dependency installed. Contract checks use targeted standard-library tests, not full OpenAPI schema validation.
- Owner states repository is public. Local policy updated; remote visibility not queried or changed. No push.
- B01 architecture candidate available; OpenAPI is initial subset, full validation and review pending.
- B02 role policy only; no OIDC/MFA issuer, sessions or persistent identity.
- B03 exact-money domain local tests passed; integration into pricing, ledger adapter and provider registry pending.
- B04 PostgreSQL SQL slice passed; trusted application adapter, restricted writer role/RLS, outbox consumer and restore/upgrade pending.
- PostgreSQL lab stopped; only synthetic fixtures. No providers or funds.
- Staged diff check initially flagged psql table-header trailing spaces (line 26). Original transcript preserved; exception scoped to this evidence file only.

# F01-003 dependency admission and reproducibility
Scope: local laboratory only. Public registry retrieval in project-local target/admission-f01-003; no installation into the host, production or provider accounts.
- Initial JWT 9.3.1 rejected: GHSA-h395-gr6q-cpjc. Patched 10.3.0 RustCrypto graph rejected: transitive crypto-bigint, curve25519-dalek and rsa findings. Both original reports are retained.
- PostgreSQL 0.19.15 driver-only graph: 86 registry packages checked against checksums and OSV; no returned findings. Final JWT 10.3.0 aws_lc_rs-only graph: 102 packages, registry checksums verified, no returned OSV findings; exact final Cargo.lock graph equals evidence/f01-003/final-packages.json. Inventory and license expressions retained. This is technical admission for laboratory, not independent security review or production certification.
- OpenAPI 3.1 validator passed the current document. The isolated Python tool environment has pip advisories and is not admitted as runtime or as a reusable certified toolchain. Do not use it to establish production safety.
- Dependency cache resides under ignored target; Git backup covers code, lock and reports, not crate archives or installed tools. Rehydrate from the official registry using Cargo.lock, verify checksums and repeat advisory review before a new admission. No credentials in Git.
Local commands, from repository root:
```sh
export CARGO_HOME="$PWD/target/admission-f01-003/cargo-home"
cargo test --locked --offline
cargo fmt --check
cargo clippy --locked --offline --all-targets -- -D warnings
python3 scripts/test_oidc_signatures.py
bash scripts/test_rust_postgres.sh
```
The two integration tests are deliberately ignored by the default cargo test and executed by their explicit laboratory runners. No external identity issuer, client keys, real funds or provider integration. Synthetic identity tokens are not evidence of a complete OIDC login.

# Matriz de pruebas — DDA-RECONCILIATION-001

Regla: PASS solo si se ejecutó en esta misión. Logs en `logs/`; metadatos y SHA-256 en `commands/*.json` y `inventories/command-results.json`.

Host: Kali WSL2. HEAD de ejecución de laboratorio: `9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a`. `CARGO_HOME=target/admission-f01-003/cargo-home` en el árbol original.

## Gobierno y memoria

| Suite | Resultado | Evidencia |
|---|---|---|
| `projectctl verify` (F02 original y worktree) | PASS — 47 eventos, 60 artefactos, head `ee964ca9…` | `logs/projectctl-verify.log` |
| `projectctl resume` | PASS — F02, dirty false, checkpoint F02-011-PUBLISHED | `logs/projectctl-resume.log` |
| `verify_governance.py` | PASS | `logs/verify-governance.log` |
| `unittest discover -s tests` | PASS — 69 tests | `logs/python-unittest.log` |
| `phasectl.py plan F02` | PASS | `logs/phasectl-plan-f02.log` |
| `projectctl` en `main` | NOT_RUN — `scripts/projectctl.py` ausente en main | inventario de árbol main |
| `verify_f01_gate.py` / `verify_f02_admission.py` sin `--candidate` | NOT_RUN efectivo — EXIT 2 usage | logs correspondientes |
| Manifiesto `evidence/f02-011/manifest.json` | PASS — 36/36 hashes | verificación previa a tests |

## Compilación y unidad

| Suite | Resultado | Evidencia |
|---|---|---|
| `cargo fmt --check` | PASS | `logs/cargo-fmt.log` |
| `cargo clippy --locked --offline --all-targets -- -D warnings` | PASS | `logs/cargo-clippy.log` |
| `cargo test --locked --offline` | PASS — 80 unit + 3; ignorados PG no ejecutados aquí | `logs/cargo-test.log` |
| `cargo build --release --locked --offline --bins --examples` | PASS; hashes = `evidence/f02-011/release.sha256` | `logs/release-hashes.log` |
| frontend `npm ci --offline --ignore-scripts` | PASS | `logs/frontend-npm-ci.log` |
| frontend lint / unit 19 / unit all 36 / build | PASS | logs frontend-* |
| OIDC `npm ci --offline` caché default | FAIL ENOTCACHED (conservado) | `logs/oidc-npm-ci.log` |
| OIDC `npm ci --offline --cache` admitida | PASS — 40 paquetes | `logs/oidc-npm-ci-admitted-cache.log` |

## PostgreSQL real aislado y backend

| Suite | Resultado | Evidencia |
|---|---|---|
| `test_postgres_lab.sh` | PASS | log |
| `test_postgres_residual.sh` | PASS | log |
| `test_rust_postgres.sh` | PASS | log |
| `test_settlement.sh` | PASS | log |
| `test_oidc_binding.sh` primer intento | FAIL — venv 3.14 sin cryptography | `logs/test-oidc-binding.log` |
| `test_oidc_binding.sh` reintento tras restaurar venv 3.13 | PASS | `logs/test-oidc-binding-rerun.log` |
| `test_oidc_http.sh` primer intento | FAIL — mismo venv | `logs/test-oidc-http.log` |
| `test_oidc_http.sh` reintento | PASS | `logs/test-oidc-http-rerun.log` |
| `test_oidc_signatures.py` | PASS | log |
| `test_order_approval.sh` | PASS | log |
| `test_policy_registry.sh` | PASS | log |
| `test_compliance_intent.sh` | PASS | log |
| `test_lifecycle_integrated.sh` | PASS | log |
| `DDA_B19_FULL_SCHEMA=1 test_financial_closure.sh` | PASS | log |
| `test_institutional_api.sh` | PASS | log |
| `DDA_B18_RECOVERY=1 test_institutional_api.sh` | PASS — backup/restore/crash | `logs/test-institutional-api-b18.log` |
| `test_portal_order_legacy.sh` | PASS | log |
| `security_inventory.py` | FAIL — KeyError `arrayvec 0.7.9`; script aserta 102 crates | `logs/security-inventory.log` |

## Frontend E2E / portal

| Suite | Resultado | Evidencia |
|---|---|---|
| `test_frontend_u01.sh` | PASS — visual 7/7, outage 1/1 | log |
| `test_frontend_u02.sh` | FAIL — identity 1/6; `/portal-api/access/admin` 401≠403; cookie invalidada | logs u02 y rerun |
| `test_portal_u03a.sh` (sin flag) | PASS solo PostgreSQL; script hace `exit 0` sin browser | log |
| `test_portal_u03a.sh --browser` | FAIL — misma prueba identity U02 | log |
| `test_portal_u03b.sh` | FAIL — portal.spec 3/3; orders 403→401; wallets “sesión vencida” | log |
| `test_portal_u03c.sh` HTTP | PASS — 49 HTTP | log |
| `test_portal_u03c.sh --browser` | PASS — wallets/portal/quotes/outage | log |
| `test_portal_u03c_order.sh` HTTP y `--browser` | PASS | logs |
| `test_portal_u03c_registration.sh` HTTP y `--browser` | PASS — registration 1/1 | logs |

## Criptografía y testnet (D011)

| Suite | Resultado | Evidencia |
|---|---|---|
| `test_native_wallet_interoperability.py` | PASS — 131 checks | log |
| `test_native_wallet_protocol_feasibility.py` | PASS — 23 checks | log |
| `evidence/f02-011/testnet-initial.py` (5 redes, solo lectura) | PARTIAL — 4/5; Sepolia `rpc.sepolia.dev` OPEN_CONNECTION_ERROR; script EXIT 0 | log |
| `evidence/f02-011/testnet-final.py` (Sepolia alternativo) | PASS — chain id `0xaa36a7` | log |
| Wallet app real, BIP-322, EIP-1271, estado on-chain, clave física | NOT_RUN / OPEN según checkpoint | ACTUAL.json |

## Entorno limpio

| Paso | Resultado |
|---|---|
| clone GitHub F02 | PASS — SHA `9e1a409` |
| projectctl verify/resume en clon | PASS |
| cargo fetch --locked + test --offline | PASS — 80 unit |
| frontend npm ci/lint/test/build | PASS |
| 25 migraciones PG 18.4 | PASS |
| `test_postgres_lab.sh` en clon | FAIL esperado por ruta fija |

## No ejecutado (explícito)

- Suite B19 load (`test_backend_load.py`) — requiere laboratorio institucional vivo con env B19; NOT_RUN
- `verify_backend_acceptance.py` con artefactos B19 — NOT_RUN
- `test_recovery_upgrade.py` — NOT_RUN
- Firefox/WebKit Playwright — NOT_RUN (solo Chromium)
- Certificación host/OS/Chromium completa — NOT_RUN
- Push, merge a main, fondos, producción — no ejecutados (prohibido)

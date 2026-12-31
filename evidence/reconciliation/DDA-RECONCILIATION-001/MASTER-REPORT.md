# Informe maestro de reconciliación 1:1 — DDA-RECONCILIATION-001

Fecha de ejecución: 2026-12-31.  
Raíz: `/home/wundah/devops-digital-assets`.  
Remoto: `https://github.com/DevOps-Solutions-IA/devops-digital-assets`.  
Misión: reconciliar, no desarrollar funciones nuevas. No se hizo merge a `main`. No se activaron fondos, producción ni firmas de cliente.

**La reconciliación no se declara terminada.** Quedan divergencias abiertas, suites FAIL reejecutadas y residuales F02 OPEN.

## 1. Host original (Kali)

Esta sesión corre en el host local declarado por `governance/PROJECT.json`.

- Hostname: `DESKTOP-TRKDQC9`
- SO: Kali GNU/Linux Rolling 2026.2
- Kernel: `Linux 6.18.58.1-microsoft-standard-WSL2`
- Conclusión: **es Kali sobre WSL2**, no un Kali bare-metal distinto. Sí es la máquina local original del proyecto. La paridad local-remoto **no** queda PENDING por falta de acceso al host.

`user_info` inicial (WSL2) coincide con la re-verificación.

## 2. Estado Git re-verificado

Al inicio el checkout era `main` @ `64f4a9184918d25bb45ab8d1828ba32f47fb9a09`, no la rama F02 reclamada en el prompt. Tras `git fetch`, `git ls-remote` y GitHub API:

| Rama | Local | Remoto | Paridad |
|---|---|---|---|
| `main` | `64f4a9184918d25bb45ab8d1828ba32f47fb9a09` | igual | GO |
| `phase/f00-foundation` | `0826cce860245c4c16a9fe5bef123d58d0bc3c95` | `16844b438afa7c0aa160458f5e59fc7c0b7e0833` | NO-GO (local +1) |
| `phase/f01-financial-backend` | `a2e7f82fd6687c81c5bc26c0e5172f82cffd2e44` | igual | GO |
| `phase/f02-enterprise-frontend` | `9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a` | igual | GO |

El SHA F02 reclamado (`9e1a409…`) es correcto **como tip publicado**, no como checkout inicial. Checkpoint F02: `F02-011-PUBLISHED`.

Worktree Antigravity conservado: `target/worktrees/f02-u03d-agy-20261226` @ `d35e4b52f14fb3bd1bc41eb53339ab24f6eb1607` (detached, limpio).

Sin tags, sin stash. `git fsck --full` OK. 22 blobs dangling, ningún commit perdido.

PR #1 F00→main sigue OPEN. `main` no protegido. Repo PUBLIC.

Para laboratorios con ruta fija se cambió el checkout original a F02. El worktree de reconciliación temporal se retiró; no se tocó el de Antigravity.

Detalle: `inventories/BRANCHES-AND-COMMITS.md`, `inventories/LOCAL-REMOTE-PARITY.md`.

## 3. Gobierno leído y comandos canónicos

Se leyeron AGENTS.md, PROJECT.json, MASTER-PROMPT (V3 en F02), ENGINEERING, WORKFLOW, PRODUCT, phase-contracts, STACK, SECURITY, MEMORY, ACCEPTANCE, AGENT-PROTOCOL, AI-EXECUTION, DESIGN-SYSTEM, DECISIONS, RISKS, DELIVERY, ADRs, checkpoints y journal.

En F02:

- `python3 scripts/projectctl.py verify` → PASS, head `ee964ca9c6213dd9b7e8722d3ba0a042b7a5d4ce16362418fbc0255e682950f7`, 47 eventos, 60 artefactos históricos
- `python3 scripts/projectctl.py resume` → PASS, dirty false, F02 IN_PROGRESS, F03/F04 BLOCKED, `NO_GO_REAL_FUNDS`

En `main`, `projectctl.py` no existe; `memory/ACTUAL.json` de main sigue en F00. Eso es vista de rama, no el estado F02.

`main` en disco al inicio tenía `?? apps/` = solo artefactos ignorables (`node_modules`, `dist`, `test-results`).

## 4. Completitud de código (inventario, sin reescritura)

Presente en F02 @ `9e1a409` (971 archivos versionados):

- Backend Rust (`src/domain`, `src/adapters`, binarios institutional/portal/identity)
- Frontend React/TS `apps/enterprise-web`
- PostgreSQL: 25 migraciones `0001`–`0025` + tests SQL
- OpenAPI y contratos frontend `contracts/`
- SDK `sdk/institutional.py`
- Adaptadores nativos `src/adapters/native_wallet.rs` (biblioteca; checkpoint declara portal/registro durable OPEN)
- Ledger, identidad/RBAC, compliance, wallets, quotes, settlement, reconciliation
- Scripts de laboratorio, tests Rust/Python/Playwright, docs ADR-0001..0022

U04–U07: NOT_STARTED. U03: PARTIAL_LOCAL_PASS. No se duplicó arquitectura.

## 5. Memoria y evidencia

- Journal F02 íntegro (verify PASS)
- Manifiesto F02-011: 36/36 hashes coinciden
- Recibos D009 presentes (`evidence/f02-011-publication/receipt.json`)
- Historia no reconstruida ni reescrita
- Fallos de esta misión conservados (OIDC venv, U02, U03B, npm OIDC offline, security_inventory)

## 6. Reproducibilidad desde cero

Clon limpio: `/home/wundah/dda-reconciliation-clean-001` desde GitHub, rama F02, SHA `9e1a409`.

Ejecutado PASS: verify/resume, `cargo fetch --locked`, `cargo test --locked --offline` (80 unit), fmt, npm ci/lint/test/build, initdb PG 18.4, 25 migraciones.

FAIL documentado: `scripts/test_postgres_lab.sh` en el clon, porque exige `/home/wundah/devops-digital-assets`.

Procedimiento: `RECOVERY-PROCEDURE.md`.

## 7. Validación exhaustiva

Ver `inventories/TEST-MATRIX.md`. Resumen:

PASS ejecutado: gobierno F02, fmt, clippy, 80 unit Rust, release hashes F02-011, frontend lint/unit/build, PostgreSQL lab/residual/rust, settlement, OIDC (tras reparar venv), órdenes, policy, compliance, lifecycle, financial closure esquema completo, API institucional, B18 backup/restore, U01 visual+outage, U03C HTTP y browser de esquema completo, 131+23 checks nativos, Sepolia alternativo, 4/5 testnet iniciales.

FAIL ejecutado y conservado:

1. Primer OIDC: venv apuntaba a Python 3.14. Reintento PASS tras relink a 3.13.12.
2. U02 browser y U03A `--browser`: identity espera 403 y recibe 401; cookie de sesión invalidada al cargar portal/wallets.
3. U03B browser: 3/3; overview llega a mostrar conteo y luego orders 401; wallets “sesión vencida”.
4. `security_inventory.py`: KeyError licencia `arrayvec 0.7.9`; el script sigue anclado a 102 crates.

NOT_RUN: load B19, recovery_upgrade, Firefox/WebKit, certificación de host, gates `--candidate` mal invocados (EXIT 2 usage).

PARTIAL: testnet 5 redes — 4 PASS, Sepolia original connection error; el script sale 0. Endpoint alternativo PASS.

No se declara PASS de U02/U03B actuales. Los PASS históricos de checkpoint no sustituyen esta reejecución.

## 8. Candidato e integración

Candidato verificable: **`9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a`** en `phase/f02-enterprise-frontend`, ya publicado.  
No hay commits F02 locales pendientes. No se publicó nada nuevo. Merge a `main`: NO-GO.

## 9. Archivos recuperados y exclusiones

Sin fuente versionable huérfana. Residuos inventariados en `inventories/RECOVERED-FILES.md` y `inventories/EXCLUDED-ARTIFACTS.md`.

## 10. Dictamen por alcance

| Alcance | Dictamen |
|---|---|
| Paridad Git `main` / F01 / F02 | **GO** |
| Paridad Git `phase/f00-foundation` | **NO-GO** |
| Integridad journal/checkpoint F02 | **GO** |
| Compilación backend/frontend original y clon | **GO** |
| Migraciones PostgreSQL | **GO** |
| Suites backend F01 reejecutadas | **GO** |
| U01 | **GO** |
| U02 browser en tip actual | **NO-GO** |
| U03C esquema completo HTTP/browser | **GO** |
| U03B browser histórico | **NO-GO** |
| Inventario SBOM script actual | **NO-GO** |
| Criptografía nativa offline | **GO** |
| Testnet solo lectura | **PARTIAL** |
| Cierre de fase F02 | **NO-GO** |
| Merge a main / CI protección | **NO-GO** |
| Fondos reales / producción | **NO-GO** |
| Reconciliación 1:1 declarada terminada | **NO-GO** |

## 11. Bloqueos

- F02 incompleto: U03D/E, U04–U07, registro durable de wallets nativas, BIP-322, wallet app, clave física
- Regresión actual de arneses U02/U03A-browser/U03B frente a UI de portal posterior
- `security_inventory.py` desfasado respecto al lock de 139 crates
- Scripts de laboratorio atados a una ruta absoluta
- Deriva de Python 3.14 vs venv 3.13
- Disco 100 % / ~5.8 GiB libres al cierre de pruebas; sin cleanup
- `main` desprotegido; F00 remoto atrasado; PR #1 abierto
- Sin off-host redundancy; certificación externa pendiente
- Publicación adicional solo por integrador D006/D009

## 12. Evidencias

Directorio: `evidence/reconciliation/DDA-RECONCILIATION-001/`  
Hashes: `hashes/SHA256SUMS` (generado al cierre).

SHA final del candidato: `9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a`.

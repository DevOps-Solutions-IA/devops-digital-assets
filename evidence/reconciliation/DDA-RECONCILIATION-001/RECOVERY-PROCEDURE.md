# Procedimiento de recuperación desde entorno limpio

Objetivo: recuperar código, dependencias, compilaciones, PostgreSQL, migraciones, estado documental y checkpoint. Laboratorio únicamente. Sin fondos reales.

## 0. Identidad

- Remoto oficial: `https://github.com/DevOps-Solutions-IA/devops-digital-assets`
- Rama de publicación F02: `phase/f02-enterprise-frontend`
- SHA verificado: `9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a`
- Checkpoint: `memory/checkpoints/F02-011-PUBLISHED.json`
- Journal head: `ee964ca9c6213dd9b7e8722d3ba0a042b7a5d4ce16362418fbc0255e682950f7` (47 eventos)

Esta misión clonó a `/home/wundah/dda-reconciliation-clean-001` y obtuvo el mismo SHA.

## 1. Recuperar código

```bash
git clone --branch phase/f02-enterprise-frontend --single-branch \
  https://github.com/DevOps-Solutions-IA/devops-digital-assets.git /ruta/limpia
cd /ruta/limpia
git rev-parse HEAD   # debe ser 9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a
```

## 2. Estado documental

```bash
python3 scripts/projectctl.py verify
python3 scripts/projectctl.py resume
```

En el clon de esta misión: PASS, 47 eventos, 60 artefactos históricos, checkpoint F02-011-PUBLISHED.

`projectctl` **no existe** en `main` @ `64f4a91`.

## 3. Dependencias

Toolchain observado en el host original: Rust 1.92.0, Node 22.22.2, npm 11.7.0, PostgreSQL 18.4, Python 3.13.12 (admitido) y 3.14.10 (por defecto del sistema).

```bash
cargo fetch --locked
cd apps/enterprise-web && npm ci --ignore-scripts
```

Cachés locales no versionadas (no están en GitHub):

- `target/admission-f01-003/cargo-home`
- `target/admission-f01-003/wheels` y `target/admission-f01-014/wheels`
- `target/admission-f01-005/` (OIDC Node)
- `target/admission-f01-014/validator-venv` (Python 3.13 + cryptography 51.0.1)

Sin esas cachés, `npm ci --offline` del laboratorio OIDC falla (`ENOTCACHED`). En el host original se recuperó con `--cache target/admission-f01-005/npm-cache`.

El venv debe usar Python 3.13. Si `/usr/bin/python3` es 3.14, hay que apuntar `validator-venv/bin/python3` a `/usr/bin/python3.13`.

## 4. Compilar backend y frontend

```bash
cargo fmt --check
cargo test --locked --offline
cargo clippy --locked --offline --all-targets -- -D warnings
cargo build --release --locked --offline --bins --examples
cd apps/enterprise-web && npm run lint && npm test && npm run build
```

En el clon limpio de esta misión: fetch locked, 80 tests unitarios Rust PASS, fmt PASS, lint/unit/build frontend PASS.

Hashes release F02-011 coincidieron en el árbol original tras rebuild.

## 5. PostgreSQL y migraciones

```bash
PG=/usr/lib/postgresql/18/bin
# initdb aislado, socket Unix, listen vacío
for f in database/migrations/*.sql; do psql -v ON_ERROR_STOP=1 -f "$f"; done
```

En el clon: 25 migraciones aplicadas, PostgreSQL 18.4, 63 tablas de usuario. Cluster detenido y conservado en `/tmp/dda-clean-pg.akOt7J`.

## 6. Servicios y pruebas de laboratorio

Los scripts `scripts/test_*.sh` y varios `.py` **exigen**:

```text
/home/wundah/devops-digital-assets
```

En otra ruta fallan de inmediato (`clean-path-hardcoded-lab` EXIT 1). Para continuar el laboratorio hay que trabajar en esa raíz, con:

- venv 3.13 restaurado
- binarios release presentes
- Chromium, `cast`/`anvil`, PostgreSQL 18

Arranque típico documentado: `governance/CLI-RUNBOOK.md` y scripts `scripts/test_*.sh`. Suites U03C HTTP/browser del esquema completo se reejecutaron PASS en la raíz original durante esta misión.

## 7. Continuar desde el checkpoint correcto

Tras `projectctl resume` en F02:

- Fase activa: F02 IN_PROGRESS
- F00/F01 LOCAL_CLOSED
- F03/F04 BLOCKED
- Decisión: NO_GO_REAL_FUNDS
- Siguiente acción canónica: integrar verificador nativo en registro PostgreSQL/API/BFF; U03D/E y U04–U07 abiertos
- Conservar worktree Antigravity

No declarar cierre de F02. No merge a `main`. No fondos reales.

## 8. Artefactos fuera de Git

Ver `inventories/excluded-artifacts.json`. Bundles: `/home/wundah/devops-digital-assets-backups/` y `/home/wundah/.local/share/devops-digital-assets-backups/`. Restaurar bundles solo con `projectctl verify-backup` en destino aislado; no restore sobre el árbol de trabajo.

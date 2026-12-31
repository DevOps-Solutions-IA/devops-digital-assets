# Artefactos excluidos de Git — DDA-RECONCILIATION-001

No se imprimen secretos. Los laboratorios generan PIN/passwords efímeros bajo `target/`; no se copiaron a la evidencia pública de reconciliación.

## Dentro del árbol, no versionar

- `/target/` — compilados, clusters PostgreSQL de laboratorio, Chromium profiles, caches Cargo/npm, worktrees
- `apps/enterprise-web/node_modules/`, `dist/`, `test-results/`, `playwright-report/`
- `labs/oidc/node_modules/` (creado en esta misión)
- `__pycache__/`
- `.env`, `.env.*`, `*.pem`, `*.key`, `/private/` — no presentes en la raíz al auditar

## Fuera del repositorio, conservar

| Ubicación | Contenido | Recuperación |
|---|---|---|
| `/home/wundah/devops-digital-assets-backups/` | bundles F01-014/015/017 y preflight | `git clone`/`bundle verify` en directorio aislado |
| `/home/wundah/.local/share/devops-digital-assets-backups/` | bundle `dda-90b53736…` | igual |
| `/home/wundah/devops-remote-control-artifacts-f02/` | blobs 2026-12-14, ajenos al manifiesto Git actual | no mezclar con F02-011; conservar |
| `/home/wundah/dda-reconciliation-clean-001/` | clon limpio de esta misión | puede borrarse solo con autorización; no es el original |
| `/tmp/dda-clean-pg.akOt7J` | PG de recuperación, detenido | no contiene fondos; datos de laboratorio vacíos de esquema aplicado |

## Bases y secretos

No se halló cluster PostgreSQL de sistema aceptando en `/var/run/postgresql:5432` (`pg_isready` sin respuesta). Cluster Debian 17 `main` figuraba `down`. Los datos durables de prueba viven en `target/pg-*` ignorados. Recuperación: no restaurar encima del original; usar scripts B18 ya reejecutados (`DDA_B18_RECOVERY=1`).

JSON: `inventories/excluded-artifacts.json`.

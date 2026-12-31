# Inventario de archivos recuperados — DDA-RECONCILIATION-001

## Código versionable no consolidado

No se encontró trabajo fuente versionable sin commit en:

- checkout original
- worktree Antigravity `target/worktrees/f02-u03d-agy-20261226` (porcelain vacío salvo ignorados)

El commit F00 `0826cce` ya estaba committed en local; no era WIP suelto. Su contenido ya viaja en F01/F02 publicados.

No se creó rama de recuperación: no había delta versionable huérfano que consolidar.

## Residuos clasificados (no recuperados a Git)

| Ruta | Clasificación |
|---|---|
| `apps/enterprise-web/node_modules/` | dependencias; ignorado en F02 |
| `apps/enterprise-web/dist/` | build; regenerado en esta misión |
| `apps/enterprise-web/test-results/` | Playwright |
| `labs/oidc/node_modules/` | instalado en esta misión desde caché admitida |
| `target/` | builds, labs PG, caches, worktrees |
| `evidence/reconciliation/` | entregables de esta misión, no publicados |
| `sdk/__pycache__/`, `tests/__pycache__/`, `scripts/__pycache__/` | bytecode |

En checkout `main` al inicio, `?? apps/` contenía solo `dist`, `node_modules` y `test-results` residuales de un checkout F02 previo. No eran fuente.

`evidence/f01-007/` existía vacío en el árbol de `main`; no se reconstruyó historia.

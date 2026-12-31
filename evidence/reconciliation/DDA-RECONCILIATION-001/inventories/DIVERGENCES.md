# Registro de divergencias — DDA-RECONCILIATION-001

Política: no reescribir historia, no force-push, no merge a main, no autoaprobación.

| ID | Divergencia | Resolución | Estado |
|---|---|---|---|
| DIV-001 | Prompt inicial afirmaba rama activa F02; checkout real al inicio era `main` @ `64f4a91` | Re-verificado; se inspeccionaron todas las ramas | CERRADA (documentada) |
| DIV-002 | `memory/ACTUAL.json` en `main` describe F00 IN_PROGRESS; F02 describe F02 IN_PROGRESS | Cada rama conserva su memoria; no se mezcló | CERRADA (no se alteró historia) |
| DIV-003 | `phase/f00-foundation` local `0826cce` vs remoto `16844b4` | Contenido ya publicado vía F01/F02; no se empujó F00 | ABIERTA (paridad de esa rama) |
| DIV-004 | Worktree Antigravity en `d35e4b5` (F02-010), tip F02 en `9e1a409` | Conservado; 3 commits posteriores ya publicados | CERRADA (NADA SE PIERDE) |
| DIV-005 | `/usr/bin/python3` ahora es 3.14.10; venv admitido se creó para 3.13.12 y el symlink `python3` del venv apuntaba a 3.14 | Relink local del venv a `/usr/bin/python3.13`; primer fallo OIDC conservado | MITIGADA en laboratorio local; deriva de host ABIERTA |
| DIV-006 | `scripts/security_inventory.py` exige 102 crates y licencias `evidence/f01-003/jwt-aws-licenses.json`; lock F02 tiene 139 paquetes | No se modificó el script (misión: no features). FAIL registrado | ABIERTA |
| DIV-007 | Suites históricas U02 / U03A `--browser` / U03B fallan en el tip actual: el portal cliente carga wallets/overview; labs antiguos no aplican migraciones 0023+; BFF borra cookie ante 401 | Fallos conservados; U03C con esquema completo y `--browser` PASS | ABIERTA (regresión de arneses históricos vs UI actual) |
| DIV-008 | Scripts de laboratorio exigen `PWD=/home/wundah/devops-digital-assets` | Clon limpio no puede ejecutarlos; migraciones manuales sí | ABIERTA (reproducibilidad de ruta) |
| DIV-009 | `main` GitHub no protegido; repo PUBLIC; política F00 en `main` decía `private only` | No se cambió visibilidad ni protección | ABIERTA (gobierno remoto) |
| DIV-010 | `projectctl.py` no existe en `main` | verify/resume se ejecutaron en F02 | CERRADA (documentada) |
| DIV-011 | Disco 99–100 %; checkpoint histórico citaba 18 GiB libres; observado 14→5.8 GiB | No se limpió `target/`; no se autorizó cleanup | ABIERTA (R003) |
| DIV-012 | Python por defecto 3.14.10 vs STACK 3.13.12 | Tests de laboratorio reejecutados con venv 3.13 tras relink | MITIGADA |

No se resolvió ninguna divergencia reescribiendo Git ni alterando evidencia histórica.

# DDA-CLOSE-001 — cierre local posible, sin fingir puertas externas

HEAD permanece `79dea44ba5a3f2587f32f103f14f99d8bce04f23`. No hay commit ni push.
`memory/ACTUAL.json` y el journal no se reescribieron. F02 sigue `IN_PROGRESS`.

El producto completo no puede cerrarse en una pasada: F03/F04, main, fondos reales, producción y certificación externa siguen bloqueados.

## Qué se ejecutó

1. Gobernanza: lectura canónica, `projectctl verify` PASS, `resume` PASS, raíz/rama/SHA/worktrees verificados.
2. Diffs sucios del árbol central y de los worktrees de arreglo: se conservaron. El árbol central ya contenía los arreglos coherentes de inventario, rutas de laboratorio, cookie de sesión, `connect_lab` y Playwright. Los worktrees no se borraron. Antigravity `target/worktrees/f02-u03d-agy-20261226` @ `d35e4b5` permanece.
3. Laboratorios auténticos de reconciliación: inventario 139, U02, U03A `--browser`, U03B, regresiones U01/U03C/OIDC/PostgreSQL, `cargo fmt/clippy/test/build`.
4. Siguiente acción D011: registro PostgreSQL aditivo `0026`, API/BFF, nonce de servidor, caducidad, consumo único, renovación, revocación, revisión de cumplimiento distinta y auditoría histórica de pruebas U03C.
5. Evidencia de fallos conservada: inventario con Python del host; U03B primera corrida; registro browser 429; registro nativo HTTP 503.

## Cerrado con evidencia local

- Scripts de laboratorio ya no exigen `PWD=/home/wundah/devops-digital-assets`. PostgreSQL lab desde `/tmp` PASS.
- `security_inventory.py` verifica 139 crates. PASS solo con el intérprete admitido del venv; el Python del host FAIL y se conserva.
- Cookie de sesión: 401 de capacidad ya no borra una sesión aún válida.
- `connect_lab` mapea fallo de conexión a `UNAVAILABLE`.
- U02, U03A `--browser` y U03B PASS en PostgreSQL/OIDC/Chromium reales, también después del registro nativo.
- U01, U03C HTTP+browser históricos, OIDC HTTP y PostgreSQL F01 PASS en el alcance ya ejecutado.
- Registro nativo HTTP PASS: 33 respuestas; nonce de servidor, consumo único, renovación, re-atestación, revisión distinta, revocación y auditoría `NOT_NATIVE_CHAIN_PROOF` de claves U03C Ed25519. Firmantes independientes Foundry/Ed25519. Sin fondos.

Esto es candidato local no revisado de forma independiente. No cierra U03, U03D/E ni F02.

## Permanece abierto

- UI del portal para el registro nativo.
- Aceptación de aplicación de billetera, Bitcoin/BIP-322, estado de cadena y clave física.
- U04 Command Center, U05 documentación API, U06 accesibilidad, U07 aceptación integral: no iniciados.
- Cierre de fase F02: requiere U01–U07 y puerta revisada. No se declara.
- F03/F04 BLOCKED: incorporación legal, impuestos, Cobre, liquidez, DIAN, producción, piloto, GO del propietario.
- Merge a main, fondos reales, proveedores de producción, certificación externa.
- Publicación remota de F00 fuera de `publication.ref`.
- Protección de rama / PR #1.
- Backup fuera del host: sin destino autorizado.
- Limpieza de disco: 4.5 GiB libres, 100% usado; no autorizada.

## Archivos

Modificados (36): pruebas Playwright de portal/identidad; `scripts/frontend_identity_http.py`; `scripts/security_inventory.py`; scripts `test_*.sh` y HTTP de portal; `src/institutional_api.rs`.

Nuevos: `database/migrations/0026_portal_native_wallets.sql`, `database/tests/portal_native_wallet_fixture.sql`, `scripts/test_portal_native_wallets.sh`, `scripts/test_portal_native_wallets_http.py`, `docs/architecture/ADR-0023.md`, `contracts/frontend-portal-native-wallets-v1.json`, este paquete de evidencia.

Sin seguimiento previo y no tocado: `labs/oidc/node_modules/`.

## Disco y SHA

Disco final: 4.5G libres, 100% usado. No se limpió `target/`. Laboratorios PostgreSQL retenidos, incluidos `pg-portal-native.cbK9Qu` (fallo) y `pg-portal-native.ywoqBJ` (PASS).
HEAD = origin/phase/f02-enterprise-frontend = `79dea44ba5a3f2587f32f103f14f99d8bce04f23`.

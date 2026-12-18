# B16 — Institutional API local
El servicio de laboratorio está formado por un adaptador HTTP estándar Python loopback y un trabajador de aplicación Rust compilado. Se reutiliza PostgreSQL 18 con socket Unix aislado y el emisor OIDC local admitido. No hay listener público, TLS productivo, credenciales reales ni transferencias. La capa HTTP no calcula dinero ni decide permisos. El broker OIDC existente verifica código/PKCE, firma, nonce y MFA, y emite UUID de sesión PostgreSQL; la API recibe ese UUID como Bearer opaco. No acepta ID token JWT directo ni tenant/role en el cuerpo. En la prueba E2E el broker entrega la sesión al SDK sin imprimirla; la integración de login/callback público y TypeScript de cliente pertenece a la fase posterior. La API no genera tokens de usuario por sí misma.
## Operaciones y alcance
- GET /v1/health: readiness local con esquema PostgreSQL y configuración sintética; GET /v1/live: proceso HTTP independiente de PG. X-Request-ID correlaciona trazas B17.
- POST /v1/quotes: operador con MFA y clave idempotente; verificación de screening y wallet, precio exacto, modelo persistido/refit B15, cinco ofertas sintéticas, RFQ completo e inmutable. Conflicto de misma clave con parámetros distintos: 409. Replay histórico devuelve original, incluso si la última versión de modelo falla; no autoriza aceptación de quote vencido. Quote id es identificador público adicional en versión 0.3.0.
- GET /v1/quotes/{quote_id}: operador/aprobador; sin costos internos.
- POST /v1/quotes/{quote_id}/accept: operador MFA, digest exacto, sin cambios monetarios.
- POST /v1/quotes/{quote_id}/approve: aprobador distinto MFA y clave idempotente; orden y outbox atómicos.
- GET /v1/orders/{order_id}, POST /v1/orders/{order_id}/cancel: aprobador MFA; state machine y cancelación existente.
- POST /v1/webhooks/bank: observación Cobre sintética autenticada HMAC-SHA256. Canonical JSON y firma generables con SDK sign_bank_observation; valida firma antes de conectar a PG. Idéntico replay recorded=false, conflicto 409, transición o cantidad inválida 422, firma inválida 401. No ejecución real.
- GET /v1/order-events?after_id=0&limit=100: proyección pública del outbox, firma HMAC por tenant sobre bytes exactos de payload, cursor estable, relectura/replay verificable por SDK. No es el envelope interno ni envío automático de callbacks externos; se mantiene la frontera explícita de laboratorio.
## Controles
30 peticiones por minuto UTC por tenant/principal, persisten entre sesiones. Bloqueos y revalidación después de espera, aislamiento tenant y scopes PostgreSQL. El endpoint de webhook no usa el Bearer humano: clave efímera de fuente. Límite de cuerpo 16 KiB, host exacto loopback, máximo 8 workers de transporte y timeout; rechazo duplicación Content-Length, Transfer-Encoding y origen no admitido. JSON estrictamente generado para errores en ES/EN; saturación previa a headers usa EN fallback. No se registra Authorization/cuerpo.
## Ejecución verificable
Desde raíz y con CARGO_HOME admitido:
- cargo build --locked --offline --release
- bash scripts/test_institutional_api.sh (19 migraciones, nuevo cluster local aislado, issuer Chromium/MFA y API mediante SDK, se detienen solo los procesos del propio laboratorio, se conserva el cluster)
- python3 scripts/generate_institutional_contract.py; target/admission-f01-014/validator-venv/bin/openapi-spec-validator contracts/openapi-v1.json
- sdk/institutional.py: generado determinísticamente; sin dependencias adicionales. El consumidor recibe sesión y clave de evento fuera de banda; no incluirlas en Git/log.
La implementación es estrictamente local, sin SLA productivo, carga sostenida ni aceptación de despliegue. B17: ver docs/operations/B17-OBSERVABILITY.md. B18: ver docs/operations/B18-SECURITY-RESILIENCE.md (secretos sintéticos privados, recuperación y controles locales). B19 aceptación integral pendiente.

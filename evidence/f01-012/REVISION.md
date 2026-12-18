# Dictamen B16 separado
Revisor /root/revision_b16, agente técnico separado del integrador, autorizado expresamente por el propietario, solo lectura, no escritor ni publicador.
Candidato 749144d2ebc1b9eca1b491a8ff60a78d557ad1f1, padre 1fb00cd352e0be6ceaf720ec21c2164b1faa9a88.
Dictamen recibido:
"Verifiqué git show, 46 paths, git diff --check exit0, no delta Cargo.lock/lock OIDC, 41/41 hashes de manifiesto F01-011 base, ambos hashes Release (institutional_api y .rlib) OK, 74 Rust y 38 gobernanza PASS. Logs comprometidos prueban OpenAPI validado, SDK generado, nueve operaciones HTTP reales con PostgreSQL y OIDC/MFA auténtico, ámbitos/tenant aislados, cuota durable, idempotencia concurrente/replay y conflicto, mínimos datos, errores localizados, webhook fiat HMAC tampering/replay/conflicto 409/constraint 422, feed firmado por tenant, modelo persistido/refit/replay, framing negativo; fuente/revisor carrera antes 201/1 registro, después 403/0; replay histórico sobre nuevo modelo inválido PASS; regresión financiera y build exit0, fallos conservados."
"Conforme a criterios canónicos B16, dictamen DOMAIN_LOCAL_PASS en alcance laboratorio, sin residual bloqueante identificado. Transporte Python stdlib loopback + Rust worker/stdin y Unix socket local, no Axum/TLS público ni login público; feed pull firmado, no entrega callback externa; emisores/proveedores/modelos sintéticos, sin fondos reales. B17–B19, F02, producción, CI, integración main y auditorías externas no certificadas. Recomiendo registrar cierre local B16/paso03 y D006 solo si verificaciones de memoria, sanitización y SHA remoto pasan. No certificación humana, externa, legal ni financiera."
## Matriz de aceptación
| Criterio | Dictamen | Evidencia |
|---|---|---|
| OpenAPI/SDK | DOMAIN_LOCAL_PASS | formal validator, determinismo generación, nueve respuestas reales |
| Auth/scopes | DOMAIN_LOCAL_PASS | OIDC browser MFA, sesión PG, rol DB, wrong role y cross tenant |
| Rate limits | DOMAIN_LOCAL_PASS | límite durable por principal, entre sesiones, HTTP429 |
| Idempotencia | DOMAIN_LOCAL_PASS | peticiones concurrentes, conflict, aprobación/cancelación, replay sobre modelo inválido |
| Webhooks | DOMAIN_LOCAL_PASS | entrada Cobre HMAC real local, firma inválida, replay y conflictos; feed outbox firmado tenant |
| Errores y mínimos datos | DOMAIN_LOCAL_PASS | ES/EN, schema Error, proyecciones sin costo privado, framing negativos |

# DEVOPS DIGITAL ASSETS • Informe de desarrollo F01-010

**Estado** F01 abierta, paso 02 en revisión. F00 cerrada localmente. F02 bloqueada. La rama de desarrollo es phase/f01-financial-backend. Base F01-009 en 5de776da8380e91f3be07763b29ff1f1f4140db3. El checkpoint identifica el commit técnico y el manifiesto contiene los hashes del cambio.

## Qué funciona hoy

En laboratorio, una organización puede obtener una cotización simulada, aceptar condiciones fijas y aprobarlas con otra identidad. El sistema comprueba cumplimiento, autorización de la wallet y fondeo observado. Reconcilia el banco, el proveedor y la contabilidad, registra asientos por activo, genera documentos ilustrativos y conserva las excepciones. La ejecución se realiza mediante bibliotecas Rust, funciones PostgreSQL y pruebas. Todavía falta la superficie institucional para operar como aplicación.

| Contrato | Evidencia implementada | Límite de la comprobación |
|---|---|---|
| B01 | Arquitectura, amenazas, contratos OpenAPI y eventos | Diseño y validación de esquemas. Servicio HTTP pendiente |
| B02 | OIDC, PKCE, MFA, Chromium, sesiones PostgreSQL, separación y rotación de claves | Credenciales efímeras. La rotación se ensayó con dos claves en el verificador |
| B03 | USD, COP, USDC y USDT en cinco combinaciones de activo y red, unidades enteras y redondeo explícito | Registro local |
| B04 | Partida doble, idempotencia, compensación y consumo concurrente | La carga sostenida corresponde a la aceptación posterior |
| B05 | Cumplimiento, beneficiarios, límites, sanciones, origen y revisión | Observaciones sintéticas |
| B06 | Firma de autorización, destino, nonce, vigencia y revocación | Claves de prueba |
| B07 | Eventos fiat autenticados, extractos separados y devolución autorizada | Sin conexión bancaria comercial |
| B08 | Ofertas autenticadas de cinco fuentes simuladas | Sin liquidez externa |
| B09 | Costos, capacidad, vigencia, riesgo y desviación | Selección de laboratorio |
| B10 | Comisión configurable, margen esperado, probabilidad y reproducción | Las decisiones antiguas sin insumos completos conservan ese límite |
| B11 | Aceptación, aprobación, fondeo, cancelación y bloqueo ante incertidumbre | Sin reintento automático de operaciones inciertas |
| B12 | Transacción de valor cero en Anvil, tres confirmaciones, gas y reorganización | Compromiso de los términos, sin movimiento de tokens |
| B13 | Conciliación triple, rectificación sin borrar originales, revisión unilateral y compensación dual | Una sola discrepancia permanece en revisión hasta disponer de más evidencia |
| B14 | Principal separado de ingresos, costos estimados, escenarios tributarios, factura y nota crédito | Sin validez fiscal ni habilitación oficial |
| B15 | Modelo reproducible, persistencia, prueba fuera de muestra y uso en RFQ | Datos sintéticos, sin autorización financiera autónoma |

## Cuánto falta para F02

El paso 01 tiene build publicado. Los 15 contratos del paso 02 tienen evidencia parcial local y requieren dictamen separado. Los cuatro contratos siguientes siguen sin iniciar en la memoria oficial. El cociente 15/19 mide cobertura inicial y no equivale a progreso porcentual ni permite proyectar una fecha.

1. **Terminar 02.** Un revisor distinto del autor debe contrastar B01–B15 con los criterios de governance/phase-contracts.json y registrar hallazgos, identidad, SHA y dictamen. Corregir cualquier defecto y verificar el cierre.
2. **03 • B16.** API institucional, SDK, permisos, límites, webhooks y errores localizables.
3. **04 • B17.** Métricas, trazas, registros sanitizados, salud, alertas y procedimientos.
4. **05 • B18.** Seguridad, dependencias, fallos, concurrencia, respaldo y restauración real aislada.
5. **06 • B19.** Prueba integral, carga, recuperación, objetivos de servicio y recuperación acordados, revisión separada y cierre formal de F01.
6. **07 • F02.** Una vez cerrada F01, construir diseño corporativo, identidad, portal cliente, centro de operaciones, API y documentación, calidad visual y accesibilidad, y aceptación bilingüe U01–U07.

F03 cubre habilitación jurídica, bancaria, fiscal y de proveedores. F04 cubre piloto e infraestructura productiva. Ninguna está habilitada por este build.

## Expediente de revisión

- [Integración final](integration02.txt) con 14 migraciones y tres pruebas Rust explícitas. Verifica rectificación, bloqueo unilateral, pérdida del recibo, compensación, devoluciones y documentos.
- [Chromium](browser02.txt), [rotación](rotation01.txt) y [sesiones](binding.txt). Seis pruebas Rust explícitas distintas en este checkpoint, además de 74 unitarias. Las pruebas del adaptador y del registro de políticas conservan su evidencia anterior en F01-009.
- [Gobernanza](governance.txt) con 37 pruebas. [Comandos y códigos de salida](exits.log), [build](release.txt) y [SHA-256](release.sha256). El artefacto es una biblioteca optimizada.
- Revisión del autor únicamente. CI remota y certificación independiente no acreditadas. El almacenamiento local registró 96 % de uso. Se conservaron los laboratorios y los fallos anteriores.

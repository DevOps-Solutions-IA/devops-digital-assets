# DDA-CLOSE-002 — UI nativa de laboratorio y consolidación F02

Candidato local. No cierra U03, U03D/E, F02, F03 ni F04.
Revisión independiente: OPEN. Fondos reales: NO-GO.

## Baseline

Al iniciar esta continuación, HEAD local y `origin/phase/f02-enterprise-frontend` coincidían en `79dea44`.
Durante la ejecución, otro escritor publicó `fe690430ef9a430dc22e81154181cf6d43dc4750` (`F02 publish native wallet registry candidate and lab fixes`). Tras `git fetch`, local y GitHub coincidían en ese SHA, con el delta de UI aún sin commit.
`main` permanece `64f4a9184918d25bb45ab8d1828ba32f47fb9a09`.
Journal: 47 eventos, verify PASS. `ACTUAL.json` no se reescribió.

## Qué se implementó

Portal cliente y revisión de cumplimiento consumen las rutas BFF nativas ya existentes:
- listado, alta, desafío, prueba, renovación, re-atestación
- decisión distinta APPROVE/REJECT y revocación
- auditoría histórica (`NOT_NATIVE_CHAIN_PROOF` para claves U03C)

El mensaje de desafío se muestra con saltos de línea preservados para firmar el texto exacto.
La primera corrida browser FAIL se conserva: `innerText` colapsaba el mensaje multilínea.

## Pruebas ejecutadas

Ver `TEST-MATRIX.md`. No se declara PASS de pruebas no ejecutadas.

## Abierto

- Aceptación de aplicación de billetera, Bitcoin/BIP-322, estado de cadena, clave física
- U04 Command Center, U05 API docs, U06 a11y, U07 aceptación integral
- Cierre F02, merge a main, F03/F04, producción, certificación externa
- Revisión técnica independiente de este candidato

# Matriz de paridad local-remoto — DDA-RECONCILIATION-001

Fuente: `git fetch --prune origin` + `git ls-remote origin` el 2026-12-31. GitHub API confirmó los mismos SHA y `protected: false` en las cuatro ramas. Repositorio PUBLIC.

| Ref | Local | Remoto | Paridad SHA | Commits no publicados |
|---|---|---|---|---|
| `main` | `64f4a9184918d25bb45ab8d1828ba32f47fb9a09` | igual | SÍ | 0 |
| `phase/f01-financial-backend` | `a2e7f82fd6687c81c5bc26c0e5172f82cffd2e44` | igual | SÍ | 0 |
| `phase/f02-enterprise-frontend` | `9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a` | igual | SÍ | 0 |
| `phase/f00-foundation` | `0826cce860245c4c16a9fe5bef123d58d0bc3c95` | `16844b438afa7c0aa160458f5e59fc7c0b7e0833` | NO | 1 (`0826cce`) |

Rama central de publicación vigente (D009): `phase/f02-enterprise-frontend` @ `9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a`. Coincide local/remoto.

`main` no se actualizó. Merge a main permanece bloqueado.

Esta máquina **es** el host local declarado (`/home/wundah/devops-digital-assets`). Es Kali sobre WSL2, no un Kali bare-metal distinto. La reconciliación local-remoto se ejecutó aquí; no queda PENDING por falta de acceso al host original.

JSON: `inventories/local-remote-parity.json`.

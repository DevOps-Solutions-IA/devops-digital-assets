# Inventario de ramas y commits — DDA-RECONCILIATION-001

Observado: 2026-12-31. Host: Kali GNU/Linux Rolling 2026.2 sobre WSL2 (`DESKTOP-TRKDQC9`, kernel `6.18.58.1-microsoft-standard-WSL2`). Raíz: `/home/wundah/devops-digital-assets`. Remoto: `https://github.com/DevOps-Solutions-IA/devops-digital-assets.git` (visibilidad PUBLIC).

## Ramas locales y remotas

| Rama | SHA local | SHA remoto (`git ls-remote`) | Relación |
|---|---|---|---|
| `main` | `64f4a9184918d25bb45ab8d1828ba32f47fb9a09` | `64f4a9184918d25bb45ab8d1828ba32f47fb9a09` | coinciden |
| `phase/f00-foundation` | `0826cce860245c4c16a9fe5bef123d58d0bc3c95` | `16844b438afa7c0aa160458f5e59fc7c0b7e0833` | local adelante 1, atrás 0 |
| `phase/f01-financial-backend` | `a2e7f82fd6687c81c5bc26c0e5172f82cffd2e44` | `a2e7f82fd6687c81c5bc26c0e5172f82cffd2e44` | coinciden |
| `phase/f02-enterprise-frontend` | `9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a` | `9e1a40994ecd6eea7fde5e4f08ad0eafe702b37a` | coinciden |

No hay tags. No hay stashes. `git fsck --full` terminó 0; 22 blobs dangling, ningún commit dangling.

## Ancestría

`main` ⊂ `phase/f00-foundation` ⊂ `phase/f01-financial-backend` ⊂ `phase/f02-enterprise-frontend`.

El commit local no publicado de F00 (`0826cce`) **sí está contenido** en F01 y F02. El remoto `phase/f00-foundation` permanece en `16844b4`. PR #1 (`phase/f00-foundation` → `main`) sigue OPEN; `refs/pull/1/head` = `16844b4`.

Conteos: F01 = 48 commits; F02 = 85 commits. Tip F02: `F02 checkpoint 011 D009 publication receipt`.

## Worktrees

| Ruta | HEAD | Estado |
|---|---|---|
| `/home/wundah/devops-digital-assets` | `9e1a409` `phase/f02-enterprise-frontend` | usado para laboratorios con ruta fija |
| `/home/wundah/devops-digital-assets/target/worktrees/f02-u03d-agy-20261226` | `d35e4b52f14fb3bd1bc41eb53339ab24f6eb1607` detached | limpio; ancestro de F02; trabajo Antigravity **conservado** |

Al inicio de la misión el checkout original era `main` @ `64f4a91`. Se cambió a F02 solo para ejecutar scripts con `PWD` fijo. No se eliminó el worktree Antigravity.

## Commit F00 no publicado en su rama

```
0826cce860245c4c16a9fe5bef123d58d0bc3c95
F00: enterprise local master prompt, bilingual corporate stack and phase gates
```

No se hizo push: D006/D009 autorizan publicación en la rama de `governance/PROJECT.json` (`phase/f02-enterprise-frontend`), no un avance unilateral de `phase/f00-foundation`.

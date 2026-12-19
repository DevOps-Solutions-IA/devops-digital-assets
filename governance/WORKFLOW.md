# Workflow V3
Local active phase F01. Preserve F00 closure and F01-001. Phases F00 → F01 → F02; external F03/F04 locked. State vocabulary NOT_STARTED, IN_PROGRESS, PARTIAL_LOCAL_PASS (contract), DOMAIN_LOCAL_PASS (contract), LOCAL_PASS, LOCAL_CLOSED, BLOCKED, FAIL. Local closure is not official certification. Contract closure requires full acceptance evidence and separate review; partial results stay partial.
1. Recover: verify journal chain, projection, artifacts, Git baseline and dirty state. If mismatch stop; diagnose; explicit recovery only.
2. Plan: select open contract, dependencies, impact, test commands, scope, risk and acceptance. No new phase while predecessor open.
3. Execute: one writer per scope; delegated worktree isolated, no changes to central state. Keep original failures.
4. Verify: focal and affected regression, then full phase gate. Record actual exit and hashes; distinguish observed from planned.
5. Integrate: review diff, check paths/overlap, independently execute applicable tests; commit coherent local changes. Record snapshot event with predecessor digest and existing baseline; commit memory/evidence separately or coherently, no self-reference.
6. Handoff: resume packet, residuals and blockers. Release agent only after durable state and verified manifest.
7. Recover: if interrupted, don't reset. Preserve dirty diff/worktree; verify journal, reconstruct projection if appropriate, restore to separate directory and compare.
No push/PR/remote visibility change/deployment in LOCAL_ONLY. Public permitted but sanitized. Formal remote protection/CI/review deferred, never marked PASS. Owner approval required for phase release; current tool does not automatically close contracts or phases.

## D006 — publicación controlada autorizada por el propietario (2026-12-17)
LOCAL_ONLY continúa para ejecución y pruebas. La única excepción de escritura remota es publicar mediante fast-forward/no-force el candidato local validado, con código y evidencias sanitizados, en la rama indicada por governance/PROJECT.json publication.ref. Esta excepción prevalece sobre prohibiciones previas de push solo para esa rama y por el integrador. No autoriza merge a main, cambios de visibilidad, despliegue, fondos reales, F02 ni certificación independiente. Verificar memoria, build, pruebas y escaneo de historial antes de publicar, y comparar SHA remoto tras el push.

D008 authorizes only the dedicated F01 local closure mechanism and separate technical review. Ordinary record still rejects phase mutation. F02 remains BLOCKED even after F01 LOCAL_CLOSED until its separate authorization and dedicated admission. No deployment, main merge or external certification.

## D009 — F02 laboratory admission (2026-12-19)
Owner authorizes the dedicated open-f02 gate from F01-017-PUBLISHED, after F01 LOCAL_CLOSED and verified D008 closure. The new central branch is phase/f02-enterprise-frontend; publication extends D006 only to this branch under D009, non-force and sanitized. F01 stays LOCAL_CLOSED, all 19 B contracts immutable in state, F03/F04 BLOCKED, NO_GO_REAL_FUNDS, no main integration or production. F02 U01–U07 tracked separately; no ordinary record may mutate phase. Separate identified read-only technical review for each candidate.

# CLI runbook (provider-neutral)
cd /home/wundah/devops-digital-assets
python3 scripts/projectctl.py verify
python3 scripts/projectctl.py resume
python3 scripts/phasectl.py plan F01
python3 -m unittest discover -s tests -v
cargo fmt --check; cargo test --locked --offline; cargo clippy --locked --offline --all-targets -- -D warnings
For material progress prepare JSON input using prompts/RECORD-TEMPLATE.json; supply exact previous digest from resume; record only facts. python3 scripts/projectctl.py record --input /path/to/input.json --expect DIGEST. No phase closure through record. For projection drift: first preserve dirty file/diff, verify journal, then recover-projection --expect DIGEST. For backup: clean tree, projectctl backup --destination /path/outside/repo; verify-backup --bundle PATH. No restore over original tree. No push, deployment, provider funds, or edits outside project. Recovery and independent acceptance are distinct.

For delegated tasks, use handoffctl.py with an assignment file and designated worktree. Review and run the tests separately; no agent launch is automated.

## D006 — publicación controlada autorizada por el propietario (2026-12-17)
LOCAL_ONLY continúa para ejecución y pruebas. La única excepción de escritura remota es publicar mediante fast-forward/no-force el candidato local validado, con código y evidencias sanitizados, en la rama indicada por governance/PROJECT.json publication.ref. Esta excepción prevalece sobre prohibiciones previas de push solo para esa rama y por el integrador. No autoriza merge a main, cambios de visibilidad, despliegue, fondos reales, F02 ni certificación independiente. Verificar memoria, build, pruebas y escaneo de historial antes de publicar, y comparar SHA remoto tras el push.

## D008 — closure gate F01 only
Owner expressly authorized a separate reviewed local closure (evidence/f01-017/owner-authorization.json). The ordinary record command cannot close or reopen a phase. The dedicated close-f01 command requires the exact previous journal digest, 19 previously accepted domains, committed immutable authorization/gate/separate-review artifacts matching the reviewed candidate, unchanged financial release hashes and current read-only gate verification. It can only set F01 LOCAL_CLOSED; F02–F04 remain BLOCKED and NO_GO_REAL_FUNDS. No main integration or external certification. Verification of historical close events validates the committed proof without requiring local build files in an isolated recovery.

## D009 — F02 laboratory admission (2026-12-19)
Owner authorizes the dedicated open-f02 gate from F01-017-PUBLISHED, after F01 LOCAL_CLOSED and verified D008 closure. The new central branch is phase/f02-enterprise-frontend; publication extends D006 only to this branch under D009, non-force and sanitized. F01 stays LOCAL_CLOSED, all 19 B contracts immutable in state, F03/F04 BLOCKED, NO_GO_REAL_FUNDS, no main integration or production. F02 U01–U07 tracked separately; no ordinary record may mutate phase. Separate identified read-only technical review for each candidate.

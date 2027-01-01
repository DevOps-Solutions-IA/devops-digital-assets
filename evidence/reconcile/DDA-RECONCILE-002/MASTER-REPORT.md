# DDA-RECONCILE-002 — linear local/GitHub reconciliation of F02

Date: 2026-12-31 / 2027-01-01 UTC.
Branch: `phase/f02-enterprise-frontend`.
Published start SHA: `408727cf8e9a5317b4b5818a1181d69b3486a0d7` equal to origin at start.
F02 remains IN_PROGRESS. U03 remains PARTIAL_LOCAL_PASS. NO_GO_REAL_FUNDS.
This pack does not close F02, U03, U03E, U04–U07, F03, F04, or claim DOMAIN_LOCAL_PASS.

## Already linear at start

- F02 local SHA = GitHub SHA `408727c`
- `main` and F01 local = remote
- No unpublished F02 commits
- Journal verify PASS, sequence 47, head `ee964ca9c6213dd9b7e8722d3ba0a042b7a5d4ce16362418fbc0255e682950f7`
- Memory last checkpoint still `F02-011-PUBLISHED` (journal lag vs four later published F02 commits)

Published F02 commits after F02-011 `9e1a409`:

- `79dea44` DDA-RECONCILIATION-001 evidence
- `fe69043` native registry candidate
- `9f5b10e` native portal UI
- `408727c` U03D documents/history (HEAD = origin at pack start)

## Gaps executed in this pack

1. Preserved dirty worktree diffs without deleting worktrees.
2. Ignored `/labs/oidc/node_modules/` so installed lab deps are not versionable dirt.
3. Recorded rustfmt failure on published `frontend_identity.rs`, then applied rustfmt only.
4. Revalidated compile, unit, frontend, SBOM, U02, native registry HTTP/browser, U03D HTTP/browser on HEAD `408727c` plus the uncommitted rustfmt/gitignore tree.
5. First independent read-only review returned FAIL because this pack was incomplete; that review is retained as `review-1.json`.
6. Command JSON exit codes and SHA-256 values were checked against logs (`COMMAND-AUDIT.json`, result PASS). `cargo-fmt.json` remains FAIL (exit 1) as the published-HEAD defect.
7. Pack-level `SHA256SUMS` covers every pack artifact except the sums file itself.
8. Antigravity worktree `target/worktrees/f02-u03d-agy-20261226` remains CLEAN at `d35e4b5`.
9. F00 local `0826cce` is one commit ahead of origin `16844b4`. Publication is not authorized for F00; the divergence is documented and left unpushed.
10. Premature `memory/checkpoints/F02-012.json` draft (baseline `408727c`, written before the evidence commit) is preserved as `preserve/F02-012.premature-draft.json`. The real F02-012 checkpoint is created only after the evidence commit, with baseline equal to that new HEAD.

## Test tree scope

Original revalidation commands record `git_head_at_execution` = `408727c`. `preserve/head-during-tests.txt` confirms that HEAD. After `cargo fmt --check` failed on published HEAD, rustfmt was applied to `src/bin/frontend_identity.rs` and `.gitignore` gained `/labs/oidc/node_modules/`. Subsequent tests ran on that dirty tree. Heavy tests were not rerun later because disk is ~3.7G free / 100% used. Current `cargo fmt --check` on the dirty tree is PASS (`logs/cargo-fmt-current.log`).

## Not closed by this pack

- Independent review of remaining unreviewed published candidates (`fe69043`, `9f5b10e`, `408727c`)
- U03E, U04–U07, wallet app, BIP-322, chain state, physical key
- F02 LOCAL_CLOSED, main, F03/F04, funds, production, external certification
- F00 remote publication (`publication.ref` authorizes only `refs/heads/phase/f02-enterprise-frontend`)
- Journal/checkpoint alignment is a protocol step after this pack is committed (`record` requires baseline == current HEAD)

## Worktrees preserved

- `target/worktrees/f02-u03d-agy-20261226` @ `d35e4b5` CLEAN
- `target/worktrees/f02-fix-connect-map` @ `79dea44` dirty; diff in `preserve/connect-map.diff`
- `target/worktrees/f02-fix-inventory-labs` @ `79dea44` dirty; diff in `preserve/inventory-labs.diff`

## Review status

- review-1: `RECONCILE_REVIEW_FAIL` retained (`review-1.json`). The three critical findings are enumerated in `review-1-findings.md` without altering the FAIL record.
- review-2: `RECONCILE_REVIEW_PASS` by separate-readonly-reviewer-2, agent `26219018-93e2-40b6-b935-920740a79f28` (`review-2.json`). Zero critical findings. Four minor non-blocking notes. Not external certification. Does not close F02.
- This writer does not self-approve as independent reviewer.
- After review-2, `review-2.json` and `review-1-findings.md` were added and `SHA256SUMS` regenerated.

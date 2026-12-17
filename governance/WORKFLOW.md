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

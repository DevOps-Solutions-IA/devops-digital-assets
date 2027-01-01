# F02-015 residual risks

- U03 remains PARTIAL_LOCAL_PASS. No close-u03 gate. Ordinary record cannot close U03 or F02.
- Owner wallet-app acceptance OPEN. Chromium laboratory used Foundry EVM and a disposable BIP-322 helper, not the owner wallet.
- Physical key acceptance OPEN.
- Account chain-state OPEN: public identity/tip only; no balance, UTXO or custody query.
- Contract wallets, EIP-1271, SIWE, EIP-712 remain OPEN.
- SQL registry test stores a structurally valid dummy BIP-322 payload; cryptography is verified in Rust, HTTP and Chromium.
- SQL first failure was MFA/session reuse after R01, not a 0030 crypto defect. First log retained.
- R01 xmin oracle distinguishes persist-first from TOCTOU after adverse commit in this isolated cluster; it is not a distributed clock proof.
- Review-1 minors retained: original R01 oracle weakness is reduced but not a formal linearizability proof; check_portal_contracts.py is invoked by native/final SQL laboratories.
- Disk remains near capacity (~4.1G free). Worktrees and evidence were not deleted.
- bitcoin 0.33.0-beta exists; pin remains 0.32.8. No unrelated crate novelty upgrade.
- Whole host/OS not certified. LAB_ONLY. NO_GO_REAL_FUNDS.

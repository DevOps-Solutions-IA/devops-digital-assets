# F02-015 master report — BIP-322 laboratory candidate

Start HEAD: `a39d909c73bae2ae76c275c1f159e2f8bbacd387` = origin = ls-remote. Journal sequence 50, head `072b002323abd21e75130dd249e9add2e19ab10bd9a00d989aa01717fda19214`, verify PASS. Original order baseline `81622408f15793150accc69b3757dd20c5a5bba6` is an ancestor. FORWARD ONLY.

## Already done before this continuation

R01-R05 candidate `3cc4a7c` + F02-013; U03E `5abdd24`/`6cf7c52` + F02-014 `a39d909`; independent reviews 1-4 PASS with minors retained. U03 PARTIAL_LOCAL_PASS. U04-U07 NOT_STARTED. F02 IN_PROGRESS.

## Newly executed

- Admitted `bip322` 0.0.13 and `bitcoin` 0.32.8 after provenance, license, pin, checksum, OSV 0 and offline locked build.
- Fail-closed BIP-322 verification for `bip122` mainnet, testnet3 and signet. Unknown networks and EVM-as-Bitcoin denied. Testnet and signet share `tb1` encoding; chain_id is bound in the signed challenge.
- Official BIP-322 P2WPKH/P2TR vectors and disposable P2WPKH keys. Negatives: wrong network, malformed address, replay, expired challenge, wrong message.
- Expand-only migration `0030_portal_native_bip322.sql`. Historical 0001-0029 unchanged.
- HTTP 50 responses including testnet BIP-322 proof. Chromium admitted independently signed testnet BIP-322 control.
- R01 oracle strengthened with xmin linearization and forced KYB-first. First SQL failure retained (unauthenticated after R01 session/KYB state).
- Public read-only testnet identity re-verified; Bitcoin testnet3/signet genesis and tip recorded. Account state not queried.
- Wallet app and physical key recorded as external blockers.

## Not done

U03 not closed. U04-U07 not started. F02 not closed. No funds, production or main.

## Status

BIP-322 protocol laboratory: candidate implemented, pending independent review. Wallet app OPEN. Physical key OPEN. Account chain-state OPEN. U03 PARTIAL_LOCAL_PASS.

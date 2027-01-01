# External-dependency blockers (not faked)

## Actual wallet application

Owner must sign the public challenge in their own wallet application. This laboratory used disposable protocol-valid keys and Foundry/OIDC Chromium. That is not owner wallet-app acceptance. No seed, mnemonic or private key was requested.

Status: OPEN.

## Physical / hardware key

Physical key acceptance requires owner hardware. No hardware ceremony was executed.

Status: OPEN.

## Account chain-state

Public testnet genesis/chain-id and Bitcoin testnet/signet tip height were queried read-only. No address, UTXO, balance, contract or custody query was sent. F02-011 `native_wallet_state_check=false` remains true for account state.

Status: OPEN for wallet account state. Identity/tip queries recorded separately.

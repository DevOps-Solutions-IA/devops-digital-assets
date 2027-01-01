# F02-015 BIP-322 crate admission

Order: DDA-F02-FINAL-CLOSURE-001 continuation. Baseline HEAD `a39d909c73bae2ae76c275c1f159e2f8bbacd387`. LAB_ONLY. No funds.

## Provenance and pin

| Crate | Pin | crates.io checksum | License | Repository | Yanked |
|---|---|---|---|---|---|
| bip322 | 0.0.13 | 19e91927063d502c4f69bd8e6c2326c5202f021109ffa3537650de2472b101ed | CC0-1.0 | https://github.com/rust-bitcoin/bip322 | false |
| bitcoin | 0.32.8 | 1e499f9fc0407f50fe98af744ab44fa67d409f76b6772e1689ec8485eb0c0f66 | CC0-1.0 | https://github.com/rust-bitcoin/rust-bitcoin/ | false |

crates.io `bip322` max_version equals the pin 0.0.13. `bitcoin` max_version is 0.33.0-beta; 0.32.8 was pinned and unrelated crates were not upgraded.

Cargo.lock registry packages: 152. Versus F02-014 lock: 13 added, 0 removed. Archive SHA-256 matched Cargo.lock for every registry crate in `target/admission-f01-003/cargo-home`. Offline `cargo build --release --bins --examples` PASS.

New licenses recorded: CC0-1.0, MIT, MIT OR Apache-2.0, MITNFA.

## OSV

`https://api.osv.dev/v1/querybatch` on 152 crates.io packages: 0 findings. Not whole-host certification.

## Scope

Admission is for laboratory BIP-322 verification only. It is not wallet-app acceptance, chain-state, custody, settlement or funds.

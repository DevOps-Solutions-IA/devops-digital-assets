//! B06 laboratory authorization. Ed25519 keys represent synthetic wallets, not chain addresses.
use super::key_control::{valid_ed25519_key, verify_ed25519};
use super::money::{Amount, Asset};
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WalletError {
    Invalid,
    Unknown,
    Revoked,
    Mismatch,
    Expired,
    Signature,
    Replay,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Wallet {
    tenant: String,
    id: String,
    asset: Asset,
    key: [u8; 32],
    active: bool,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Intent {
    pub tenant: String,
    pub wallet: String,
    pub quote: String,
    pub nonce: String,
    pub delivery: Amount,
    pub expires_at: u64,
}
#[derive(Serialize)]
struct Wire<'a> {
    schema: &'static str,
    tenant: &'a str,
    wallet: &'a str,
    quote: &'a str,
    nonce: &'a str,
    asset: &'static str,
    units: String,
    expires_at: u64,
}
fn id(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 128
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"_-".contains(&b))
}
impl Intent {
    pub fn signing_bytes(&self) -> Result<Vec<u8>, WalletError> {
        if ![&self.tenant, &self.wallet, &self.quote, &self.nonce]
            .iter()
            .all(|s| id(s))
            || self.delivery.units() == 0
            || self.expires_at == 0
        {
            return Err(WalletError::Invalid);
        }
        serde_json::to_vec(&Wire {
            schema: "DDA_LAB_WALLET_INTENT_V1",
            tenant: &self.tenant,
            wallet: &self.wallet,
            quote: &self.quote,
            nonce: &self.nonce,
            asset: self.delivery.asset().code(),
            units: self.delivery.units().to_string(),
            expires_at: self.expires_at,
        })
        .map_err(|_| WalletError::Invalid)
    }
}
#[derive(Debug, PartialEq, Eq)]
pub struct Authorization {
    intent: Intent,
}
impl Authorization {
    pub fn intent(&self) -> &Intent {
        &self.intent
    }
}
#[derive(Default)]
pub struct Registry {
    wallets: BTreeMap<(String, String), Wallet>,
    used: BTreeSet<(String, String)>,
}
pub struct WalletExpectation<'a> {
    pub tenant: &'a str,
    pub quote: &'a str,
    pub wallet: &'a str,
    pub delivery: Amount,
}
impl Registry {
    /// Trusted administrative synthetic allowlist, not proof of actual blockchain ownership.
    pub fn allow(
        &mut self,
        tenant: &str,
        wallet: &str,
        asset: Asset,
        key: [u8; 32],
    ) -> Result<(), WalletError> {
        if !id(tenant)
            || !id(wallet)
            || matches!(asset, Asset::Usd | Asset::Cop)
            || !valid_ed25519_key(&key)
        {
            return Err(WalletError::Invalid);
        }
        let k = (tenant.to_owned(), wallet.to_owned());
        if self.wallets.contains_key(&k) {
            return Err(WalletError::Invalid);
        }
        self.wallets.insert(
            k,
            Wallet {
                tenant: tenant.into(),
                id: wallet.into(),
                asset,
                key,
                active: true,
            },
        );
        Ok(())
    }
    pub fn revoke(&mut self, tenant: &str, wallet: &str) -> Result<(), WalletError> {
        self.wallets
            .get_mut(&(tenant.into(), wallet.into()))
            .ok_or(WalletError::Unknown)?
            .active = false;
        Ok(())
    }
    pub fn authorize(
        &mut self,
        expected: WalletExpectation<'_>,
        intent: Intent,
        signature: &[u8],
        now: u64,
    ) -> Result<Authorization, WalletError> {
        let WalletExpectation {
            tenant,
            quote: expected_quote,
            wallet: expected_wallet,
            delivery: expected_amount,
        } = expected;
        let bytes = intent.signing_bytes()?;
        if intent.tenant != tenant
            || intent.quote != expected_quote
            || intent.wallet != expected_wallet
            || intent.delivery != expected_amount
        {
            return Err(WalletError::Mismatch);
        }
        if intent.expires_at <= now || intent.expires_at - now > 300 {
            return Err(WalletError::Expired);
        }
        let wallet = self
            .wallets
            .get(&(tenant.into(), intent.wallet.clone()))
            .ok_or(WalletError::Unknown)?;
        if !wallet.active {
            return Err(WalletError::Revoked);
        }
        if wallet.asset != intent.delivery.asset() {
            return Err(WalletError::Mismatch);
        }
        let key = (tenant.to_owned(), intent.nonce.clone());
        if self.used.contains(&key) {
            return Err(WalletError::Replay);
        }
        if !verify_ed25519(&wallet.key, &bytes, signature) {
            return Err(WalletError::Signature);
        }
        self.used.insert(key);
        Ok(Authorization { intent })
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use aws_lc_rs::{
        rand::SystemRandom,
        signature::{Ed25519KeyPair, KeyPair},
    };
    fn key() -> Ed25519KeyPair {
        Ed25519KeyPair::from_pkcs8(
            Ed25519KeyPair::generate_pkcs8(&SystemRandom::new())
                .unwrap()
                .as_ref(),
        )
        .unwrap()
    }
    fn fixture() -> (Registry, Ed25519KeyPair, Intent) {
        let k = key();
        let mut r = Registry::default();
        r.allow(
            "a",
            "w",
            Asset::UsdtTron,
            k.public_key().as_ref().try_into().unwrap(),
        )
        .unwrap();
        let i = Intent {
            tenant: "a".into(),
            wallet: "w".into(),
            quote: "q".into(),
            nonce: "n".into(),
            delivery: Amount::new(Asset::UsdtTron, 100),
            expires_at: 50,
        };
        (r, k, i)
    }
    fn run(r: &mut Registry, i: Intent, s: &[u8], now: u64) -> Result<Authorization, WalletError> {
        r.authorize(
            WalletExpectation {
                tenant: "a",
                quote: "q",
                wallet: "w",
                delivery: Amount::new(Asset::UsdtTron, 100),
            },
            i,
            s,
            now,
        )
    }
    #[test]
    fn valid_and_replay() {
        let (mut r, k, i) = fixture();
        let s = k.sign(&i.signing_bytes().unwrap());
        assert!(run(&mut r, i.clone(), s.as_ref(), 20).is_ok());
        assert_eq!(run(&mut r, i, s.as_ref(), 20), Err(WalletError::Replay));
    }
    #[test]
    fn wrong_key() {
        let (mut r, _, i) = fixture();
        let s = key().sign(&i.signing_bytes().unwrap());
        assert_eq!(run(&mut r, i, s.as_ref(), 20), Err(WalletError::Signature));
    }
    #[test]
    fn bound_quote_wallet_network_amount_tenant() {
        let (mut r, k, i) = fixture();
        for x in 0..5 {
            let mut t = i.clone();
            match x {
                0 => t.tenant = "b".into(),
                1 => t.quote = "other".into(),
                2 => t.wallet = "other".into(),
                3 => t.delivery = Amount::new(Asset::UsdtEthereum, 100),
                _ => t.delivery = Amount::new(Asset::UsdtTron, 101),
            };
            let s = k.sign(&t.signing_bytes().unwrap());
            assert_eq!(run(&mut r, t, s.as_ref(), 20), Err(WalletError::Mismatch));
        }
    }
    #[test]
    fn revocation_and_expiry() {
        let (mut r, k, i) = fixture();
        let s = k.sign(&i.signing_bytes().unwrap());
        assert_eq!(
            run(&mut r, i.clone(), s.as_ref(), 50),
            Err(WalletError::Expired)
        );
        r.revoke("a", "w").unwrap();
        assert_eq!(run(&mut r, i, s.as_ref(), 20), Err(WalletError::Revoked));
    }
}

//! Trusted local-only attestation adapters. No blockchain or bank network access.
use crate::domain::{
    fiat::{BankState, Observation, wire},
    wallet::Intent,
};
use aws_lc_rs::{
    hmac,
    signature::{ED25519, UnparsedPublicKey},
};
use postgres::{Client, Config, NoTls};
use std::{path::Path, time::Duration};
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    Invalid,
    Signature,
    Denied,
    Conflict,
    Constraint,
    Database,
}
fn connect(socket: &Path, port: u16, role: &str) -> Result<Client, Error> {
    if !socket.is_absolute() || !socket.is_dir() || port == 0 {
        return Err(Error::Invalid);
    }
    let mut c = Config::new();
    c.host_path(socket)
        .port(port)
        .user(role)
        .dbname("postgres")
        .connect_timeout(Duration::from_secs(3))
        .options("-c statement_timeout=5000 -c lock_timeout=3000");
    c.connect(NoTls).map_err(|_| Error::Database)
}
/// Versioned synthetic proof additionally commits to the immutable terms digest.
pub fn proof_message(intent: &Intent, terms_hash: &str) -> Result<Vec<u8>, Error> {
    if terms_hash.len() != 64
        || !terms_hash
            .bytes()
            .all(|b| b.is_ascii_digit() || b"abcdef".contains(&b))
    {
        return Err(Error::Invalid);
    }
    let mut m = b"DDA_LAB_ORDER_PROOF_V1\0".to_vec();
    m.extend_from_slice(terms_hash.as_bytes());
    m.extend_from_slice(&intent.signing_bytes().map_err(|_| Error::Invalid)?);
    Ok(m)
}
pub struct WalletStore {
    client: Client,
}
impl WalletStore {
    pub fn connect_local(socket: &Path, port: u16) -> Result<Self, Error> {
        Ok(Self {
            client: connect(socket, port, "lab_wallet_verifier")?,
        })
    }
    pub fn record(
        &mut self,
        order: i64,
        intent: &Intent,
        hash: &str,
        signature: &[u8],
    ) -> Result<bool, Error> {
        let row=self.client.query_opt("SELECT tenant,quote,wallet,asset,units,terms_hash,public_key FROM settlement.wallet_context($1)",&[&order]).map_err(|_|Error::Database)?.ok_or(Error::Invalid)?;
        let s = |i| row.try_get::<_, String>(i).map_err(|_| Error::Database);
        if s(0)? != intent.tenant
            || s(1)? != intent.quote
            || s(2)? != intent.wallet
            || s(3)? != intent.delivery.asset().code()
            || s(4)? != intent.delivery.units().to_string()
            || s(5)? != hash
        {
            return Err(Error::Invalid);
        }
        let key: Vec<u8> = row.try_get(6).map_err(|_| Error::Database)?;
        UnparsedPublicKey::new(&ED25519, key)
            .verify(&proof_message(intent, hash)?, signature)
            .map_err(|_| Error::Signature)?;
        let exp = i64::try_from(intent.expires_at).map_err(|_| Error::Invalid)?;
        self.client
            .query_one(
                "SELECT settlement.record_wallet_proof($1,$2,$3,$4,$5,$6)",
                &[
                    &order,
                    &intent.wallet,
                    &intent.nonce,
                    &hash,
                    &signature,
                    &exp,
                ],
            )
            .map_err(|_| Error::Database)?
            .try_get(0)
            .map_err(|_| Error::Database)
    }
}
fn bank_db(e: postgres::Error) -> Error {
    match e.code().map(|c| c.code()) {
        Some("42501") => Error::Denied,
        Some("23505") => Error::Conflict,
        Some("23514" | "23503" | "22023" | "22P02") => Error::Constraint,
        _ => Error::Database,
    }
}
/// Verify the authenticated canonical observation before opening a database connection.
pub fn verify_bank_observation(secret: &[u8], o: &Observation, tag: &[u8]) -> Result<(), Error> {
    if secret.len() < 32 {
        return Err(Error::Invalid);
    }
    hmac::verify(
        &hmac::Key::new(hmac::HMAC_SHA256, secret),
        &wire(o).map_err(|_| Error::Invalid)?,
        tag,
    )
    .map_err(|_| Error::Signature)
}
pub struct BankStore {
    client: Client,
    key: hmac::Key,
}
impl BankStore {
    pub fn connect_local(socket: &Path, port: u16, secret: &[u8]) -> Result<Self, Error> {
        if secret.len() < 32 {
            return Err(Error::Invalid);
        }
        Ok(Self {
            client: connect(socket, port, "lab_bank_observer")?,
            key: hmac::Key::new(hmac::HMAC_SHA256, secret),
        })
    }
    pub fn bind(&mut self, order: i64, reference: &str) -> Result<bool, Error> {
        self.client
            .query_one(
                "SELECT settlement.bind_funding($1,$2)",
                &[&order, &reference],
            )
            .map_err(|_| Error::Database)?
            .try_get(0)
            .map_err(|_| Error::Database)
    }
    pub fn record(&mut self, o: &Observation, tag: &[u8]) -> Result<bool, Error> {
        hmac::verify(&self.key, &wire(o).map_err(|_| Error::Invalid)?, tag)
            .map_err(|_| Error::Signature)?;
        let tenant: String = self
            .client
            .query_one("SELECT settlement.bank_tenant($1)", &[&o.reference])
            .map_err(bank_db)?
            .try_get(0)
            .map_err(bank_db)?;
        if tenant != o.tenant {
            return Err(Error::Invalid);
        }
        let seq = i64::try_from(o.sequence).map_err(|_| Error::Invalid)?;
        let epoch = i64::try_from(o.observed_at).map_err(|_| Error::Invalid)?;
        let status = match o.status {
            BankState::Pending => "PENDING",
            BankState::Confirmed => "CONFIRMED",
            BankState::Failed => "FAILED",
            BankState::Reversed => "REVERSED",
        };
        self.client
            .query_one(
                "SELECT settlement.record_bank($1,$2,$3,$4,$5,$6,$7,$8)",
                &[
                    &o.reference,
                    &o.event_id,
                    &seq,
                    &status,
                    &o.principal.asset().code(),
                    &o.principal.units().to_string(),
                    &epoch,
                    &tag,
                ],
            )
            .map_err(bank_db)?
            .try_get(0)
            .map_err(|_| Error::Database)
    }
}

//! Local quote persistence bridge; only an admitted synthetic selection may be published.
use crate::domain::routing::Selection;
use postgres::{Client, Config, NoTls};
use std::{path::Path, time::Duration};
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StoreError {
    Invalid,
    Database,
}
pub struct QuoteStore {
    client: Client,
}
impl QuoteStore {
    pub fn connect_local(socket: &Path, port: u16) -> Result<Self, StoreError> {
        if !socket.is_absolute() || !socket.is_dir() || port == 0 {
            return Err(StoreError::Invalid);
        }
        let mut c = Config::new();
        c.host_path(socket)
            .port(port)
            .user("lab_quote_source")
            .dbname("postgres")
            .connect_timeout(Duration::from_secs(3))
            .options("-c statement_timeout=5000");
        Ok(Self {
            client: c.connect(NoTls).map_err(|_| StoreError::Database)?,
        })
    }
    pub fn publish(
        &mut self,
        quote: &str,
        case: &str,
        wallet: &str,
        selection: &Selection,
    ) -> Result<String, StoreError> {
        let terms = selection.client_terms();
        let exp = i64::try_from(terms.expires_at).map_err(|_| StoreError::Invalid)?;
        let principal = terms.principal.units().to_string();
        let delivery = terms.delivery.units().to_string();
        let fee = terms.remuneration.units().to_string();
        let total = terms.total.units().to_string();
        self.client
            .query_one(
                "SELECT orders.publish_audited_quote($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)",
                &[
                    &quote,
                    &case,
                    &wallet,
                    &terms.principal.asset().code(),
                    &principal,
                    &terms.delivery.asset().code(),
                    &delivery,
                    &fee,
                    &total,
                    &i32::from(terms.bps),
                    &i64::from(terms.policy_version),
                    &exp,
                    &selection.audit_document(),
                ],
            )
            .map_err(|_| StoreError::Database)?
            .try_get(0)
            .map_err(|_| StoreError::Database)
    }
}

//! Restricted, local-only PostgreSQL adapter. Never accepts a tenant from the request.
use crate::domain::money::{Amount, Asset};
use postgres::{Client, Config, NoTls};
use serde_json::{Value, json};
use std::{collections::BTreeMap, path::Path, time::Duration};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Side {
    Debit,
    Credit,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Line {
    pub account: String,
    pub amount: Amount,
    pub side: Side,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AdapterError {
    InvalidInput,
    Unbalanced,
    Denied,
    Conflict,
    Constraint,
    Unavailable,
}

fn map_error(error: postgres::Error) -> AdapterError {
    match error.code().map(|c| c.code()) {
        Some("42501") => AdapterError::Denied,
        Some("23505") => AdapterError::Conflict,
        Some("23503" | "23514" | "22023" | "22P02") => AdapterError::Constraint,
        _ => AdapterError::Unavailable,
    }
}
fn valid_identifier(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 128
        && s.bytes()
            .all(|c| c.is_ascii_alphanumeric() || b"_-.:".contains(&c))
}
fn payload(lines: &[Line]) -> Result<Value, AdapterError> {
    if !(2..=100).contains(&lines.len()) {
        return Err(AdapterError::InvalidInput);
    }
    let mut sums = BTreeMap::<Asset, i128>::new();
    let mut result = Vec::with_capacity(lines.len());
    for l in lines {
        if !valid_identifier(&l.account) || l.amount.units() == 0 {
            return Err(AdapterError::InvalidInput);
        }
        let sign = match l.side {
            Side::Debit => 1,
            Side::Credit => -1,
        };
        *sums.entry(l.amount.asset()).or_default() += i128::from(l.amount.units()) * sign;
        result.push(json!({"account":l.account,"asset":l.amount.asset().code(),"side":if sign==1{"D"}else{"C"},"units":l.amount.units().to_string()}));
    }
    if sums.values().any(|x| *x != 0) {
        return Err(AdapterError::Unbalanced);
    }
    Ok(Value::Array(result))
}

pub struct ScopedLedger {
    client: Client,
}
impl ScopedLedger {
    /// Trusted laboratory configuration only; no TCP or arbitrary connection strings.
    pub fn connect_local(
        socket: &Path,
        login: &str,
        database: &str,
        port: u16,
    ) -> Result<Self, AdapterError> {
        if !socket.is_absolute()
            || !socket.is_dir()
            || !valid_identifier(login)
            || !valid_identifier(database)
            || port == 0
        {
            return Err(AdapterError::InvalidInput);
        }
        let mut config = Config::new();
        config
            .host_path(socket)
            .port(port)
            .user(login)
            .dbname(database)
            .connect_timeout(Duration::from_secs(3))
            .options("-c statement_timeout=5000 -c lock_timeout=3000");
        let client = config.connect(NoTls).map_err(map_error)?;
        Ok(Self { client })
    }
    pub fn post(
        &mut self,
        session: &str,
        key: &str,
        lines: &[Line],
        reverse: Option<i64>,
    ) -> Result<i64, AdapterError> {
        if !valid_identifier(session) || !valid_identifier(key) || reverse.is_some_and(|n| n <= 0) {
            return Err(AdapterError::InvalidInput);
        }
        let body = payload(lines)?;
        let row = self
            .client
            .query_one(
                "SELECT ledger.post_scoped($1::text::uuid,$2,$3,$4)",
                &[&session, &key, &body, &reverse],
            )
            .map_err(map_error)?;
        row.try_get(0).map_err(map_error)
    }
    pub fn pending(&mut self, session: &str, limit: i32) -> Result<Vec<(i64, i64)>, AdapterError> {
        if !valid_identifier(session) || !(1..=100).contains(&limit) {
            return Err(AdapterError::InvalidInput);
        }
        self.client
            .query(
                "SELECT event_id,journal_id FROM ledger.pending_local($1::text::uuid,$2)",
                &[&session, &limit],
            )
            .map_err(map_error)?
            .into_iter()
            .map(|row| {
                Ok((
                    row.try_get(0).map_err(map_error)?,
                    row.try_get(1).map_err(map_error)?,
                ))
            })
            .collect()
    }
    pub fn receipt(&mut self, session: &str, event_id: i64) -> Result<bool, AdapterError> {
        if !valid_identifier(session) || event_id <= 0 {
            return Err(AdapterError::InvalidInput);
        }
        self.client
            .query_one(
                "SELECT ledger.record_local_receipt($1::text::uuid,$2)",
                &[&session, &event_id],
            )
            .map_err(map_error)?
            .try_get(0)
            .map_err(map_error)
    }
    pub fn journals(
        &mut self,
        session: &str,
        after: i64,
        limit: i32,
    ) -> Result<Vec<i64>, AdapterError> {
        if !valid_identifier(session) || after < 0 || !(1..=100).contains(&limit) {
            return Err(AdapterError::InvalidInput);
        }
        self.client
            .query(
                "SELECT journal_id FROM ledger.read_journals($1::text::uuid,$2,$3)",
                &[&session, &after, &limit],
            )
            .map_err(map_error)?
            .into_iter()
            .map(|row| row.try_get(0).map_err(map_error))
            .collect()
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn line(asset: Asset, n: u64, side: Side) -> Line {
        Line {
            account: "synthetic".into(),
            amount: Amount::new(asset, n),
            side,
        }
    }
    #[test]
    fn exact_encoding_and_asset_scope() {
        let lines = [
            line(Asset::Usd, u64::MAX, Side::Debit),
            line(Asset::Usd, u64::MAX, Side::Credit),
        ];
        assert_eq!(payload(&lines).unwrap()[0]["units"], u64::MAX.to_string());
        assert_eq!(
            payload(&[
                line(Asset::UsdtTron, 1, Side::Debit),
                line(Asset::UsdtEthereum, 1, Side::Credit)
            ]),
            Err(AdapterError::Unbalanced)
        );
    }
    #[test]
    fn rejects_zero_and_bad_account() {
        assert_eq!(
            payload(&[
                line(Asset::Usd, 0, Side::Debit),
                line(Asset::Usd, 0, Side::Credit)
            ]),
            Err(AdapterError::InvalidInput)
        );
        let mut a = line(Asset::Usd, 1, Side::Debit);
        a.account = "bad account".into();
        assert_eq!(
            payload(&[a, line(Asset::Usd, 1, Side::Credit)]),
            Err(AdapterError::InvalidInput)
        );
    }
}

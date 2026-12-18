//! Typed local lifecycle commands. All authority remains in PostgreSQL.
use postgres::{Client, Config, NoTls};
use serde::Deserialize;
use serde_json::Value;
use std::{path::Path, time::Duration};
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    Invalid,
    Denied,
    Conflict,
    Constraint,
    Unavailable,
}
fn db(e: postgres::Error) -> Error {
    match e.code().map(|c| c.code()) {
        Some("42501") => Error::Denied,
        Some("23505") => Error::Conflict,
        Some("23514" | "23503" | "22023" | "22P02" | "25000") => Error::Constraint,
        _ => Error::Unavailable,
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    ClientApprover,
    OtherClientApprover,
    Finance,
    Reviewer,
}
impl Role {
    fn login(self) -> &'static str {
        match self {
            Self::ClientApprover => "lab_client_approver",
            Self::OtherClientApprover => "lab_client_other",
            Self::Finance => "lab_fin_a",
            Self::Reviewer => "lab_review_a",
        }
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Cancellation {
    ClientRequest,
    QuoteExpired,
}
impl Cancellation {
    fn code(self) -> &'static str {
        match self {
            Self::ClientRequest => "CLIENT_REQUEST",
            Self::QuoteExpired => "QUOTE_EXPIRED",
        }
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum Status {
    Cancelled,
    CompensatedLab,
    ReturnedLab,
    ReviewRequired,
    ReconciledLab,
    SimulationPending,
    AwaitingWalletAndFunding,
}
#[derive(Debug, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ClientStatus {
    pub order_id: String,
    pub quote_id: String,
    pub principal_asset: String,
    pub principal_units: String,
    pub delivery_asset: String,
    pub delivery_units: String,
    pub fee_units: String,
    pub total_units: String,
    pub wallet_ref: String,
    pub terms_hash: String,
    pub status: Status,
}
pub struct LifecycleStore {
    client: Client,
}
impl LifecycleStore {
    pub fn connect_local(socket: &Path, port: u16, role: Role) -> Result<Self, Error> {
        if !socket.is_absolute() || !socket.is_dir() || port == 0 {
            return Err(Error::Invalid);
        }
        let mut c = Config::new();
        c.host_path(socket)
            .port(port)
            .user(role.login())
            .dbname("postgres")
            .connect_timeout(Duration::from_secs(3))
            .options("-c statement_timeout=5000 -c lock_timeout=3000");
        Ok(Self {
            client: c.connect(NoTls).map_err(db)?,
        })
    }
    pub fn cancel(
        &mut self,
        session: &str,
        order: i64,
        reason: Cancellation,
    ) -> Result<bool, Error> {
        if order <= 0 {
            return Err(Error::Invalid);
        }
        self.client
            .query_one(
                "SELECT settlement.cancel_lab($1::text::uuid,$2,$3)",
                &[&session, &order, &reason.code()],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)
    }
    pub fn review(&mut self, session: &str, order: i64) -> Result<bool, Error> {
        if order <= 0 {
            return Err(Error::Invalid);
        }
        self.client
            .query_one(
                "SELECT settlement.review_compensation($1::text::uuid,$2)",
                &[&session, &order],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)
    }
    pub fn compensate(&mut self, session: &str, order: i64) -> Result<i64, Error> {
        if order <= 0 {
            return Err(Error::Invalid);
        }
        self.client
            .query_one(
                "SELECT settlement.apply_compensation($1::text::uuid,$2)",
                &[&session, &order],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)
    }
    pub fn consume(&mut self, session: &str, limit: i32) -> Result<i32, Error> {
        if !(1..=100).contains(&limit) {
            return Err(Error::Invalid);
        }
        self.client
            .query_one(
                "SELECT orders.consume_local($1::text::uuid,$2)",
                &[&session, &limit],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)
    }
    pub fn status(&mut self, session: &str, order: i64) -> Result<ClientStatus, Error> {
        if order <= 0 {
            return Err(Error::Invalid);
        }
        let v: Value = self
            .client
            .query_one(
                "SELECT orders.client_status($1::text::uuid,$2)",
                &[&session, &order],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?;
        serde_json::from_value(v).map_err(|_| Error::Constraint)
    }
}

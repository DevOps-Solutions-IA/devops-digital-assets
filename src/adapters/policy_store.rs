//! Local, synthetic policy persistence. No live tax or model admission.
use crate::domain::{
    acceptance_model::{Backtest, Model, Observation},
    financial_policy::{PolicySchedule, TaxPolicy},
};
use postgres::{Client, Config, NoTls};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{path::Path, time::Duration};
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    Invalid,
    Database,
    Missing,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ModelInput {
    pub version: u32,
    pub cutoff: u64,
    pub rates: Vec<u16>,
    pub training: Vec<Observation>,
    pub holdout: Vec<Observation>,
    pub minimum_samples: usize,
}
#[derive(Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Snapshot {
    schema: String,
    version: u32,
    input: ModelInput,
    metrics: Backtest,
}
impl ModelInput {
    pub fn evaluate(&self) -> Result<(Model, Backtest), Error> {
        let m = Model::fit(
            self.version,
            self.cutoff,
            &self.rates,
            &self.training,
            self.minimum_samples,
        )
        .map_err(|_| Error::Invalid)?;
        let metrics = m.backtest(&self.holdout).map_err(|_| Error::Invalid)?;
        Ok((m, metrics))
    }
}
/// Refit and verify a versioned persisted model before internal RFQ use.
pub(crate) fn verified_model(doc: Value) -> Result<(Model, Backtest), Error> {
    let s: Snapshot = serde_json::from_value(doc).map_err(|_| Error::Invalid)?;
    if s.schema != "DDA_SYNTHETIC_MODEL_V1" || s.version != s.input.version {
        return Err(Error::Invalid);
    }
    let (model, metrics) = s.input.evaluate()?;
    if metrics != s.metrics {
        return Err(Error::Invalid);
    }
    Ok((model, metrics))
}
pub struct PolicyStore {
    client: Client,
}
impl PolicyStore {
    pub fn connect_local(socket: &Path, port: u16, role: &str) -> Result<Self, Error> {
        if !socket.is_absolute()
            || !socket.is_dir()
            || port == 0
            || !matches!(role, "lab_fin_a" | "lab_fin_b")
        {
            return Err(Error::Invalid);
        }
        let mut c = Config::new();
        c.host_path(socket)
            .port(port)
            .user(role)
            .dbname("postgres")
            .connect_timeout(Duration::from_secs(3))
            .options("-c statement_timeout=5000");
        Ok(Self {
            client: c.connect(NoTls).map_err(|_| Error::Database)?,
        })
    }
    pub fn add_tax(&mut self, session: &str, p: TaxPolicy) -> Result<bool, Error> {
        let mut schedule = PolicySchedule::default();
        schedule.add(p).map_err(|_| Error::Invalid)?;
        let v = i32::try_from(p.version).map_err(|_| Error::Invalid)?;
        let from = i64::try_from(p.effective_from).map_err(|_| Error::Invalid)?;
        let until = i64::try_from(p.effective_until).map_err(|_| Error::Invalid)?;
        self.client
            .query_one(
                "SELECT financial_policy.add_tax($1::text::uuid,$2,$3,$4,$5,$6,$7,$8)",
                &[
                    &session,
                    &v,
                    &from,
                    &until,
                    &i32::from(p.vat_bps),
                    &i32::from(p.local_tax_bps),
                    &i32::from(p.debit_tax_bps),
                    &i32::from(p.income_tax_bps),
                ],
            )
            .map_err(|_| Error::Database)?
            .try_get(0)
            .map_err(|_| Error::Database)
    }
    pub fn tax_at(&mut self, session: &str, epoch: u64) -> Result<TaxPolicy, Error> {
        let epoch = i64::try_from(epoch).map_err(|_| Error::Invalid)?;
        let r = self
            .client
            .query_opt(
                "SELECT * FROM financial_policy.tax_at($1::text::uuid,$2)",
                &[&session, &epoch],
            )
            .map_err(|_| Error::Database)?
            .ok_or(Error::Missing)?;
        let i = |n| r.try_get::<_, i32>(n).map_err(|_| Error::Database);
        let l = |n| r.try_get::<_, i64>(n).map_err(|_| Error::Database);
        let b = |n| u16::try_from(i(n)?).map_err(|_| Error::Invalid);
        let p = TaxPolicy {
            version: u32::try_from(i(0)?).map_err(|_| Error::Invalid)?,
            effective_from: u64::try_from(l(1)?).map_err(|_| Error::Invalid)?,
            effective_until: u64::try_from(l(2)?).map_err(|_| Error::Invalid)?,
            vat_bps: b(3)?,
            local_tax_bps: b(4)?,
            debit_tax_bps: b(5)?,
            income_tax_bps: b(6)?,
        };
        let mut schedule = PolicySchedule::default();
        schedule.add(p).map_err(|_| Error::Invalid)?;
        Ok(p)
    }
    pub fn save_model(&mut self, session: &str, input: ModelInput) -> Result<bool, Error> {
        let (_, metrics) = input.evaluate()?;
        let v = i32::try_from(input.version).map_err(|_| Error::Invalid)?;
        let snapshot = Snapshot {
            schema: "DDA_SYNTHETIC_MODEL_V1".into(),
            version: input.version,
            input,
            metrics,
        };
        let document = serde_json::to_value(snapshot).map_err(|_| Error::Invalid)?;
        self.client
            .query_one(
                "SELECT financial_policy.save_model($1::text::uuid,$2,$3)",
                &[&session, &v, &document],
            )
            .map_err(|_| Error::Database)?
            .try_get(0)
            .map_err(|_| Error::Database)
    }
    pub fn load_model(&mut self, session: &str, version: u32) -> Result<(Model, Backtest), Error> {
        let v = i32::try_from(version).map_err(|_| Error::Invalid)?;
        let r = self
            .client
            .query_one(
                "SELECT financial_policy.load_model($1::text::uuid,$2)",
                &[&session, &v],
            )
            .map_err(|_| Error::Database)?;
        let doc: Option<Value> = r.try_get(0).map_err(|_| Error::Database)?;
        let s: Snapshot =
            serde_json::from_value(doc.ok_or(Error::Missing)?).map_err(|_| Error::Invalid)?;
        if s.schema != "DDA_SYNTHETIC_MODEL_V1"
            || s.version != version
            || s.input.version != version
        {
            return Err(Error::Invalid);
        }
        let (model, metrics) = s.input.evaluate()?;
        if metrics != s.metrics {
            return Err(Error::Invalid);
        }
        Ok((model, metrics))
    }
}

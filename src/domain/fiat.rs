//! B07 synthetic bank observations. No actual transfers, balances or income postings.
use super::money::{Amount, Asset};
use aws_lc_rs::hmac;
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub enum BankState {
    Pending,
    Confirmed,
    Failed,
    Reversed,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Observation {
    pub tenant: String,
    pub reference: String,
    pub event_id: String,
    pub sequence: u64,
    pub principal: Amount,
    pub observed_at: u64,
    pub status: BankState,
}
#[derive(Serialize)]
struct Wire<'a> {
    schema: &'static str,
    tenant: &'a str,
    reference: &'a str,
    event: &'a str,
    sequence: u64,
    asset: &'static str,
    minor_units: String,
    observed_at: u64,
    status: BankState,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FiatError {
    Invalid,
    Signature,
    Conflict,
    Sequence,
    Transition,
    Mismatch,
    Unknown,
}
fn id(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 128
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"_-".contains(&b))
}
pub(crate) fn wire(o: &Observation) -> Result<Vec<u8>, FiatError> {
    if ![&o.tenant, &o.reference, &o.event_id].iter().all(|s| id(s))
        || o.sequence == 0
        || o.principal.units() == 0
        || !matches!(o.principal.asset(), Asset::Usd | Asset::Cop)
    {
        return Err(FiatError::Invalid);
    }
    serde_json::to_vec(&Wire {
        schema: "DDA_SYNTHETIC_COBRE_V1",
        tenant: &o.tenant,
        reference: &o.reference,
        event: &o.event_id,
        sequence: o.sequence,
        asset: o.principal.asset().code(),
        minor_units: o.principal.units().to_string(),
        observed_at: o.observed_at,
        status: o.status,
    })
    .map_err(|_| FiatError::Invalid)
}
pub struct SyntheticBank {
    key: hmac::Key,
    expected: BTreeMap<(String, String), Amount>,
    events: BTreeMap<(String, String), Observation>,
    latest: BTreeMap<(String, String), Observation>,
    references: BTreeSet<String>,
}
#[derive(Debug, PartialEq, Eq)]
pub enum Ingest {
    Recorded,
    Replay,
}
impl SyntheticBank {
    pub fn new(secret: &[u8]) -> Result<Self, FiatError> {
        if secret.len() < 32 {
            return Err(FiatError::Invalid);
        }
        Ok(Self {
            key: hmac::Key::new(hmac::HMAC_SHA256, secret),
            expected: BTreeMap::new(),
            events: BTreeMap::new(),
            latest: BTreeMap::new(),
            references: BTreeSet::new(),
        })
    }
    pub fn expect(
        &mut self,
        tenant: &str,
        reference: &str,
        principal: Amount,
    ) -> Result<(), FiatError> {
        if !id(tenant)
            || !id(reference)
            || principal.units() == 0
            || !matches!(principal.asset(), Asset::Usd | Asset::Cop)
        {
            return Err(FiatError::Invalid);
        }
        if !self.references.insert(reference.into()) {
            return Err(FiatError::Conflict);
        }
        self.expected
            .insert((tenant.into(), reference.into()), principal);
        Ok(())
    }
    pub fn ingest(
        &mut self,
        observation: Observation,
        tag: &[u8],
        now: u64,
    ) -> Result<Ingest, FiatError> {
        let bytes = wire(&observation)?;
        hmac::verify(&self.key, &bytes, tag).map_err(|_| FiatError::Signature)?;
        let e = (observation.tenant.clone(), observation.event_id.clone());
        if let Some(prior) = self.events.get(&e) {
            return if prior == &observation {
                Ok(Ingest::Replay)
            } else {
                Err(FiatError::Conflict)
            };
        }
        if observation.observed_at > now || now - observation.observed_at > 300 {
            return Err(FiatError::Invalid);
        }
        let k = (observation.tenant.clone(), observation.reference.clone());
        if self.expected.get(&k) != Some(&observation.principal) {
            return Err(FiatError::Mismatch);
        }
        if let Some(prior) = self.latest.get(&k) {
            if prior.sequence.checked_add(1) != Some(observation.sequence)
                || observation.observed_at < prior.observed_at
            {
                return Err(FiatError::Sequence);
            }
            if !matches!(
                (prior.status, observation.status),
                (BankState::Pending, BankState::Confirmed | BankState::Failed)
                    | (BankState::Confirmed, BankState::Reversed)
            ) {
                return Err(FiatError::Transition);
            }
        } else if observation.sequence != 1 || observation.status != BankState::Pending {
            return Err(FiatError::Sequence);
        }
        self.events.insert(e, observation.clone());
        self.latest.insert(k, observation);
        Ok(Ingest::Recorded)
    }
    /// Observation only; does not represent our cash or earned income.
    pub fn confirmed_external_principal(&self, tenant: &str, reference: &str) -> Option<Amount> {
        self.latest
            .get(&(tenant.into(), reference.into()))
            .filter(|x| x.status == BankState::Confirmed)
            .map(|x| x.principal)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn a(n: u64) -> Amount {
        Amount::new(Asset::Usd, n)
    }
    fn bank() -> SyntheticBank {
        let mut b = SyntheticBank::new(&[9; 32]).unwrap();
        b.expect("a", "r", a(100)).unwrap();
        b
    }
    fn obs(n: u64, status: BankState) -> Observation {
        Observation {
            tenant: "a".into(),
            reference: "r".into(),
            event_id: format!("e{n}"),
            sequence: n,
            principal: a(100),
            observed_at: 10 + n,
            status,
        }
    }
    fn sign(o: &Observation) -> Vec<u8> {
        hmac::sign(
            &hmac::Key::new(hmac::HMAC_SHA256, &[9; 32]),
            &wire(o).unwrap(),
        )
        .as_ref()
        .to_vec()
    }
    fn apply(b: &mut SyntheticBank, o: Observation) -> Result<Ingest, FiatError> {
        let s = sign(&o);
        b.ingest(o, &s, 20)
    }
    #[test]
    fn confirmed_then_reversed() {
        let mut b = bank();
        assert_eq!(
            apply(&mut b, obs(1, BankState::Pending)),
            Ok(Ingest::Recorded)
        );
        assert_eq!(b.confirmed_external_principal("a", "r"), None);
        assert_eq!(
            apply(&mut b, obs(2, BankState::Confirmed)),
            Ok(Ingest::Recorded)
        );
        assert_eq!(b.confirmed_external_principal("a", "r"), Some(a(100)));
        assert_eq!(
            apply(&mut b, obs(3, BankState::Reversed)),
            Ok(Ingest::Recorded)
        );
        assert_eq!(b.confirmed_external_principal("a", "r"), None);
    }
    #[test]
    fn authentic_replay_conflict() {
        let mut b = bank();
        let o = obs(1, BankState::Pending);
        assert_eq!(apply(&mut b, o.clone()), Ok(Ingest::Recorded));
        assert_eq!(apply(&mut b, o.clone()), Ok(Ingest::Replay));
        let mut x = o;
        x.observed_at += 1;
        assert_eq!(apply(&mut b, x), Err(FiatError::Conflict));
    }
    #[test]
    fn tampering_and_wrong_tenant() {
        let mut b = bank();
        let mut o = obs(1, BankState::Pending);
        let s = sign(&o);
        o.principal = a(99);
        assert_eq!(b.ingest(o, &s, 20), Err(FiatError::Signature));
        let mut o = obs(1, BankState::Pending);
        o.tenant = "b".into();
        assert_eq!(apply(&mut b, o), Err(FiatError::Mismatch));
    }
    #[test]
    fn rejects_skips_and_failed_terminal() {
        let mut b = bank();
        assert_eq!(
            apply(&mut b, obs(2, BankState::Confirmed)),
            Err(FiatError::Sequence)
        );
        apply(&mut b, obs(1, BankState::Pending)).unwrap();
        apply(&mut b, obs(2, BankState::Failed)).unwrap();
        assert_eq!(
            apply(&mut b, obs(3, BankState::Confirmed)),
            Err(FiatError::Transition)
        );
    }
    #[test]
    fn reference_unique_and_future_rejected() {
        let mut b = bank();
        assert_eq!(b.expect("b", "r", a(100)), Err(FiatError::Conflict));
        let mut o = obs(1, BankState::Pending);
        o.observed_at = 21;
        assert_eq!(apply(&mut b, o), Err(FiatError::Invalid));
    }
}

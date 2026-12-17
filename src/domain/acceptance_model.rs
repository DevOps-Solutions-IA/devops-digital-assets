//! B15 deterministic, time-split synthetic acceptance calibration.
use super::routing::{AcceptanceCurve, AcceptancePoint};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Observation {
    pub id: u64,
    pub epoch: u64,
    pub fee_bps: u16,
    pub accepted: bool,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ModelError {
    Invalid,
    Duplicate,
    Insufficient,
    Leakage,
    UnknownRate,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Model {
    version: u32,
    cutoff: u64,
    points: BTreeMap<u16, u16>,
    training_ids: BTreeSet<u64>,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Backtest {
    pub observations: usize,
    pub mean_squared_error_bps_squared: u64,
    pub accepted: usize,
}
impl Model {
    pub fn fit(
        version: u32,
        cutoff: u64,
        rates: &[u16],
        rows: &[Observation],
        minimum_samples: usize,
    ) -> Result<Self, ModelError> {
        if version == 0
            || cutoff == 0
            || minimum_samples < 2
            || rows.len() > 100_000
            || rates.is_empty()
            || rates.len() > 101
            || rates.iter().any(|r| *r > 10_000)
            || rates.windows(2).any(|r| r[0] >= r[1])
        {
            return Err(ModelError::Invalid);
        }
        let mut counts: BTreeMap<u16, (u64, u64)> = rates.iter().map(|r| (*r, (0, 0))).collect();
        let mut ids = BTreeSet::new();
        for x in rows {
            if x.epoch >= cutoff {
                return Err(ModelError::Leakage);
            }
            if x.id == 0 {
                return Err(ModelError::Invalid);
            }
            if !ids.insert(x.id) {
                return Err(ModelError::Duplicate);
            }
            let c = counts.get_mut(&x.fee_bps).ok_or(ModelError::UnknownRate)?;
            c.0 += 1;
            c.1 += u64::from(x.accepted);
        }
        let mut points = BTreeMap::new();
        let mut previous = 10_000;
        for (rate, (n, k)) in counts {
            if n < minimum_samples as u64 {
                return Err(ModelError::Insufficient);
            }
            // Laplace smoothing; conservative monotonic envelope, not an unconstrained ML model.
            let probability = ((k + 1) * 10_000 / (n + 2)) as u16;
            previous = previous.min(probability);
            points.insert(rate, previous);
        }
        Ok(Self {
            version,
            cutoff,
            points,
            training_ids: ids,
        })
    }
    pub fn curve(&self) -> Result<AcceptanceCurve, ModelError> {
        AcceptanceCurve::new(
            self.version,
            self.points
                .iter()
                .map(|(&fee_bps, &probability_bps)| AcceptancePoint {
                    fee_bps,
                    probability_bps,
                })
                .collect(),
        )
        .map_err(|_| ModelError::Invalid)
    }
    pub fn probability(&self, rate: u16) -> Option<u16> {
        self.points.get(&rate).copied()
    }
    pub fn backtest(&self, rows: &[Observation]) -> Result<Backtest, ModelError> {
        if rows.is_empty() || rows.len() > 100_000 {
            return Err(ModelError::Insufficient);
        }
        let mut ids = BTreeSet::new();
        let mut errors = 0u64;
        let mut accepted = 0;
        for r in rows {
            if r.epoch < self.cutoff || self.training_ids.contains(&r.id) {
                return Err(ModelError::Leakage);
            }
            if r.id == 0 {
                return Err(ModelError::Invalid);
            }
            if !ids.insert(r.id) {
                return Err(ModelError::Duplicate);
            }
            let p = i64::from(self.probability(r.fee_bps).ok_or(ModelError::UnknownRate)?);
            let y = if r.accepted {
                accepted += 1;
                10_000
            } else {
                0
            };
            errors += (p - y).pow(2) as u64;
        }
        Ok(Backtest {
            observations: rows.len(),
            mean_squared_error_bps_squared: errors / rows.len() as u64,
            accepted,
        })
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn row(id: u64, epoch: u64, fee_bps: u16, accepted: bool) -> Observation {
        Observation {
            id,
            epoch,
            fee_bps,
            accepted,
        }
    }
    fn train() -> Vec<Observation> {
        vec![
            row(1, 1, 160, true),
            row(2, 2, 160, true),
            row(3, 3, 210, true),
            row(4, 4, 210, false),
            row(5, 5, 300, false),
            row(6, 6, 300, false),
        ]
    }
    #[test]
    fn chronological_holdout_and_determinism() {
        let t = train();
        let m = Model::fit(1, 10, &[160, 210, 300], &t, 2).unwrap();
        assert_eq!(m.probability(160), Some(7500));
        assert_eq!(m.probability(210), Some(5000));
        assert_eq!(m.probability(300), Some(2500));
        assert!(m.curve().is_ok());
        let h = [
            row(7, 10, 160, true),
            row(8, 11, 210, false),
            row(9, 12, 300, false),
        ];
        assert_eq!(
            m.backtest(&h).unwrap(),
            Backtest {
                observations: 3,
                mean_squared_error_bps_squared: 12_500_000,
                accepted: 1
            }
        );
        let mut rev = t.clone();
        rev.reverse();
        assert_eq!(Model::fit(1, 10, &[160, 210, 300], &rev, 2).unwrap(), m);
    }
    #[test]
    fn leakage_and_unseen() {
        let m = Model::fit(1, 10, &[160, 210, 300], &train(), 2).unwrap();
        assert_eq!(
            m.backtest(&[row(1, 12, 160, true)]),
            Err(ModelError::Leakage)
        );
        assert_eq!(
            m.backtest(&[row(7, 9, 160, true)]),
            Err(ModelError::Leakage)
        );
        assert_eq!(
            m.backtest(&[row(7, 11, 161, true)]),
            Err(ModelError::UnknownRate)
        );
        assert_eq!(
            Model::fit(1, 5, &[160, 210, 300], &train(), 2),
            Err(ModelError::Leakage)
        );
    }
    #[test]
    fn sparse_and_duplicate() {
        assert_eq!(
            Model::fit(1, 10, &[160, 210, 300], &train(), 3),
            Err(ModelError::Insufficient)
        );
        let mut t = train();
        t.push(t[0]);
        assert_eq!(
            Model::fit(1, 10, &[160, 210, 300], &t, 2),
            Err(ModelError::Duplicate)
        );
    }
    #[test]
    fn monotonic_envelope() {
        let t = [
            row(1, 1, 160, false),
            row(2, 1, 160, false),
            row(3, 1, 210, true),
            row(4, 1, 210, true),
        ];
        let m = Model::fit(1, 2, &[160, 210], &t, 2).unwrap();
        assert_eq!(m.probability(160), Some(2500));
        assert_eq!(m.probability(210), Some(2500));
    }
}

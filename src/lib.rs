//! F00 laboratory proof only; not an execution or custody service.
#![forbid(unsafe_code)]

pub mod domain;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Asset {
    Usd,
    Usdc,
    Usdt,
}
impl Asset {
    pub const fn decimals(self) -> u8 {
        match self {
            Self::Usd => 2,
            Self::Usdc | Self::Usdt => 6,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Money {
    pub asset: Asset,
    pub units: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    InvalidRate,
    InvalidAmount,
    AssetMismatch,
    Overflow,
    InvalidPolicy,
    NegativeMargin,
    Unbalanced,
    DuplicateConflict,
    InvalidIdentity,
}

impl Money {
    pub fn add_exact(self, rhs: Self) -> Result<Self, Error> {
        if self.asset != rhs.asset {
            return Err(Error::AssetMismatch);
        }
        Ok(Self {
            asset: self.asset,
            units: self.units.checked_add(rhs.units).ok_or(Error::Overflow)?,
        })
    }
    /// Round half up to the smallest asset unit. Rates are basis points.
    pub fn fee(self, bps: u16) -> Result<Self, Error> {
        if bps > 10_000 {
            return Err(Error::InvalidRate);
        }
        let units = (u128::from(self.units) * u128::from(bps) + 5_000) / 10_000;
        Ok(Self {
            asset: self.asset,
            units: u64::try_from(units).map_err(|_| Error::Overflow)?,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PricingPolicy {
    pub minimum_bps: u16,
    pub standard_bps: u16,
    pub maximum_bps: u16,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Quote {
    pub principal: Money,
    pub commission_bps: u16,
    pub commission: Money,
    pub customer_total: Money,
    pub provider_cost: Money,
    pub gross_margin: Money,
}

impl PricingPolicy {
    /// A candidate rate is a recommendation, never a post-acceptance adjustment.
    pub fn quote(
        self,
        principal: Money,
        candidate_bps: u16,
        provider_cost: Money,
    ) -> Result<Quote, Error> {
        if self.minimum_bps > self.standard_bps
            || self.standard_bps > self.maximum_bps
            || self.maximum_bps > 10_000
        {
            return Err(Error::InvalidPolicy);
        }
        if principal.units == 0 {
            return Err(Error::InvalidAmount);
        }
        if principal.asset != provider_cost.asset {
            return Err(Error::AssetMismatch);
        }
        if candidate_bps < self.minimum_bps || candidate_bps > self.maximum_bps {
            return Err(Error::InvalidRate);
        }
        let commission = principal.fee(candidate_bps)?;
        let margin = commission
            .units
            .checked_sub(provider_cost.units)
            .ok_or(Error::NegativeMargin)?;
        Ok(Quote {
            principal,
            commission_bps: candidate_bps,
            commission,
            customer_total: principal.add_exact(commission)?,
            provider_cost,
            gross_margin: Money {
                asset: principal.asset,
                units: margin,
            },
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    Debit,
    Credit,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Line {
    pub account: String,
    pub amount: Money,
    pub side: Side,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Journal {
    pub tenant: String,
    pub idempotency_key: String,
    pub lines: Vec<Line>,
}

/// An in-memory laboratory journal, not durable accounting.
#[derive(Default)]
pub struct LabLedger {
    journals: Vec<Journal>,
}
impl LabLedger {
    pub fn post(&mut self, journal: Journal) -> Result<bool, Error> {
        if journal.tenant.trim().is_empty()
            || journal.idempotency_key.trim().is_empty()
            || journal.lines.iter().any(|l| l.account.trim().is_empty())
        {
            return Err(Error::InvalidIdentity);
        }
        if let Some(existing) = self
            .journals
            .iter()
            .find(|j| j.tenant == journal.tenant && j.idempotency_key == journal.idempotency_key)
        {
            return if existing == &journal {
                Ok(false)
            } else {
                Err(Error::DuplicateConflict)
            };
        }
        if journal.lines.len() < 2 || journal.lines.iter().any(|l| l.amount.units == 0) {
            return Err(Error::InvalidAmount);
        }
        let mut sums = std::collections::BTreeMap::<Asset, (u128, u128)>::new();
        for line in &journal.lines {
            let pair = sums.entry(line.amount.asset).or_default();
            let value = match line.side {
                Side::Debit => &mut pair.0,
                Side::Credit => &mut pair.1,
            };
            *value = value
                .checked_add(u128::from(line.amount.units))
                .ok_or(Error::Overflow)?;
        }
        if sums.values().any(|(d, c)| d != c) {
            return Err(Error::Unbalanced);
        }
        self.journals.push(journal);
        Ok(true)
    }
    pub fn count_for(&self, tenant: &str) -> usize {
        self.journals.iter().filter(|j| j.tenant == tenant).count()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn usd(units: u64) -> Money {
        Money {
            asset: Asset::Usd,
            units,
        }
    }
    fn policy() -> PricingPolicy {
        PricingPolicy {
            minimum_bps: 50,
            standard_bps: 160,
            maximum_bps: 300,
        }
    }
    #[test]
    fn asset_scale() {
        assert_eq!(Asset::Usd.decimals(), 2);
        assert_eq!(Asset::Usdt.decimals(), 6);
        assert_eq!(Asset::Usdc.decimals(), 6);
    }
    #[test]
    fn standard_quote() {
        let q = policy().quote(usd(100_000_000), 160, usd(160_000)).unwrap();
        assert_eq!(q.commission, usd(1_600_000));
        assert_eq!(q.customer_total, usd(101_600_000));
        assert_eq!(q.gross_margin, usd(1_440_000));
    }
    #[test]
    fn dynamic_quote() {
        let q = policy().quote(usd(100_000_000), 210, usd(160_000)).unwrap();
        assert_eq!(q.commission, usd(2_100_000));
        assert_eq!(q.gross_margin, usd(1_940_000));
    }
    #[test]
    fn rate_limit() {
        assert_eq!(
            policy().quote(usd(10_000), 301, usd(1)),
            Err(Error::InvalidRate)
        );
        assert_eq!(
            policy().quote(usd(10_000), 49, usd(1)),
            Err(Error::InvalidRate)
        );
    }
    #[test]
    fn reject_loss() {
        assert_eq!(
            policy().quote(usd(10_000), 50, usd(51)),
            Err(Error::NegativeMargin)
        );
    }
    #[test]
    fn reject_zero() {
        assert_eq!(
            policy().quote(usd(0), 160, usd(0)),
            Err(Error::InvalidAmount)
        );
    }
    #[test]
    fn exact_rounding() {
        assert_eq!(usd(50).fee(100).unwrap(), usd(1));
        assert_eq!(usd(49).fee(100).unwrap(), usd(0));
    }
    #[test]
    fn checked_overflow() {
        assert_eq!(usd(u64::MAX).add_exact(usd(1)), Err(Error::Overflow));
        assert_eq!(usd(u64::MAX).fee(10_000).unwrap(), usd(u64::MAX));
    }
    #[test]
    fn reject_currency_mix() {
        assert_eq!(
            usd(1).add_exact(Money {
                asset: Asset::Usdt,
                units: 1
            }),
            Err(Error::AssetMismatch)
        );
    }
    #[test]
    fn invalid_policy() {
        assert_eq!(
            PricingPolicy {
                minimum_bps: 200,
                standard_bps: 160,
                maximum_bps: 300
            }
            .quote(usd(1), 160, usd(0)),
            Err(Error::InvalidPolicy)
        );
    }
    fn journal(tenant: &str, key: &str) -> Journal {
        Journal {
            tenant: tenant.into(),
            idempotency_key: key.into(),
            lines: vec![
                Line {
                    account: "fee_receivable".into(),
                    amount: usd(2_100_000),
                    side: Side::Debit,
                },
                Line {
                    account: "fee_revenue".into(),
                    amount: usd(2_100_000),
                    side: Side::Credit,
                },
            ],
        }
    }
    #[test]
    fn balanced_and_idempotent() {
        let mut l = LabLedger::default();
        let j = journal("alga", "q1");
        assert_eq!(l.post(j.clone()), Ok(true));
        assert_eq!(l.post(j), Ok(false));
        assert_eq!(l.count_for("alga"), 1);
    }
    #[test]
    fn conflicting_replay() {
        let mut l = LabLedger::default();
        let j = journal("alga", "q1");
        l.post(j.clone()).unwrap();
        let mut conflict = j;
        conflict.lines[0].amount.units += 1;
        assert_eq!(l.post(conflict), Err(Error::DuplicateConflict));
    }
    #[test]
    fn tenant_scoped_key() {
        let mut l = LabLedger::default();
        l.post(journal("a", "q")).unwrap();
        l.post(journal("b", "q")).unwrap();
        assert_eq!(l.count_for("a"), 1);
        assert_eq!(l.count_for("b"), 1);
    }
    #[test]
    fn no_cross_asset_balance() {
        let mut l = LabLedger::default();
        let mut j = journal("alga", "q");
        j.lines[1].amount.asset = Asset::Usdt;
        assert_eq!(l.post(j), Err(Error::Unbalanced));
        assert_eq!(l.count_for("alga"), 0);
    }
    #[test]
    fn imbalance_rejected() {
        let mut l = LabLedger::default();
        let mut j = journal("alga", "q");
        j.lines[1].amount.units -= 1;
        assert_eq!(l.post(j), Err(Error::Unbalanced));
    }
}

pub mod adapters;

pub mod institutional_api;

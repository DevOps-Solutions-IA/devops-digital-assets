//! Exact candidate quotation; no execution or customer acceptance here.
use super::money::{Amount, Asset, MoneyError};
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FeePolicy {
    pub version: u32,
    pub minimum_bps: u16,
    pub standard_bps: u16,
    pub maximum_bps: u16,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Conversion {
    pub target: Asset,
    pub numerator: u64,
    pub denominator: u64,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum QuoteError {
    Money(MoneyError),
    InvalidPolicy,
    InvalidRate,
    InvalidPrincipal,
    ZeroDelivery,
    InvalidValidity,
}
impl From<MoneyError> for QuoteError {
    fn from(error: MoneyError) -> Self {
        Self::Money(error)
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Candidate {
    principal: Amount,
    delivery: Amount,
    remuneration: Amount,
    total: Amount,
    cost: Amount,
    margin: Amount,
    bps: u16,
    policy_version: u32,
    expires_at: u64,
}
impl Candidate {
    pub fn new(
        policy: FeePolicy,
        principal: Amount,
        conversion: Conversion,
        rate_bps: u16,
        cost: Amount,
        now: u64,
        expires_at: u64,
    ) -> Result<Self, QuoteError> {
        if policy.version == 0
            || policy.minimum_bps > policy.standard_bps
            || policy.standard_bps > policy.maximum_bps
            || policy.maximum_bps > 10_000
        {
            return Err(QuoteError::InvalidPolicy);
        }
        if rate_bps < policy.minimum_bps || rate_bps > policy.maximum_bps {
            return Err(QuoteError::InvalidRate);
        }
        if principal.units() == 0 {
            return Err(QuoteError::InvalidPrincipal);
        }
        if expires_at <= now {
            return Err(QuoteError::InvalidValidity);
        }
        let delivery = principal.convert(
            conversion.target,
            conversion.numerator,
            conversion.denominator,
        )?;
        if delivery.units() == 0 {
            return Err(QuoteError::ZeroDelivery);
        }
        let remuneration = principal.fee(rate_bps)?;
        let total = principal.checked_add(remuneration)?;
        let margin = remuneration.checked_sub(cost)?;
        Ok(Self {
            principal,
            delivery,
            remuneration,
            total,
            cost,
            margin,
            bps: rate_bps,
            policy_version: policy.version,
            expires_at,
        })
    }
    pub fn client_terms(&self) -> ClientTerms {
        ClientTerms {
            principal: self.principal,
            delivery: self.delivery,
            remuneration: self.remuneration,
            total: self.total,
            bps: self.bps,
            policy_version: self.policy_version,
            expires_at: self.expires_at,
        }
    }
    pub const fn internal_cost(&self) -> Amount {
        self.cost
    }
    pub const fn internal_margin(&self) -> Amount {
        self.margin
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ClientTerms {
    pub principal: Amount,
    pub delivery: Amount,
    pub remuneration: Amount,
    pub total: Amount,
    pub bps: u16,
    pub policy_version: u32,
    pub expires_at: u64,
}

#[cfg(test)]
mod tests {
    use super::*;
    fn policy() -> FeePolicy {
        FeePolicy {
            version: 1,
            minimum_bps: 50,
            standard_bps: 160,
            maximum_bps: 300,
        }
    }
    fn usd(u: u64) -> Amount {
        Amount::new(Asset::Usd, u)
    }
    fn ratio() -> Conversion {
        Conversion {
            target: Asset::UsdtTron,
            numerator: 10_000,
            denominator: 1,
        }
    }
    #[test]
    fn exact_million_and_customer_projection() {
        let q = Candidate::new(
            policy(),
            usd(100_000_000),
            ratio(),
            210,
            usd(160_000),
            10,
            40,
        )
        .unwrap();
        let c = q.client_terms();
        assert_eq!(c.delivery, Amount::new(Asset::UsdtTron, 1_000_000_000_000));
        assert_eq!(c.remuneration, usd(2_100_000));
        assert_eq!(c.total, usd(102_100_000));
        assert_eq!(q.internal_margin(), usd(1_940_000));
    }
    #[test]
    fn reject_cost_wrong_currency() {
        assert_eq!(
            Candidate::new(
                policy(),
                usd(100),
                ratio(),
                160,
                Amount::new(Asset::Cop, 1),
                10,
                40
            ),
            Err(QuoteError::Money(MoneyError::Mismatch))
        );
    }
    #[test]
    fn reject_negative_margin() {
        assert_eq!(
            Candidate::new(policy(), usd(10_000), ratio(), 50, usd(51), 10, 40),
            Err(QuoteError::Money(MoneyError::Underflow))
        );
    }
    #[test]
    fn reject_expired_and_invalid_fee() {
        assert_eq!(
            Candidate::new(policy(), usd(100), ratio(), 160, usd(0), 40, 40),
            Err(QuoteError::InvalidValidity)
        );
        assert_eq!(
            Candidate::new(policy(), usd(100), ratio(), 301, usd(0), 10, 40),
            Err(QuoteError::InvalidRate)
        );
    }
    #[test]
    fn reject_implicit_conversion_and_overflow() {
        assert_eq!(
            Candidate::new(
                policy(),
                usd(100),
                Conversion {
                    target: Asset::Usd,
                    numerator: 1,
                    denominator: 1
                },
                160,
                usd(0),
                10,
                40
            ),
            Err(QuoteError::Money(MoneyError::InvalidRate))
        );
        assert_eq!(
            Candidate::new(policy(), usd(u64::MAX), ratio(), 160, usd(0), 10, 40),
            Err(QuoteError::Money(MoneyError::Overflow))
        );
    }
    #[test]
    fn reject_zero_delivery() {
        assert_eq!(
            Candidate::new(
                policy(),
                usd(1),
                Conversion {
                    target: Asset::Cop,
                    numerator: 1,
                    denominator: 100
                },
                160,
                usd(0),
                10,
                40
            ),
            Err(QuoteError::ZeroDelivery)
        );
    }
}

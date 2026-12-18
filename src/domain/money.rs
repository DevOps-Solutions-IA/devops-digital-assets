//! Exact asset-qualified minor units. No implicit FX or bridge.
use serde::{Deserialize, Serialize};
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum Asset {
    Usd,
    Cop,
    UsdcEthereum,
    UsdtEthereum,
    UsdtTron,
}
impl Asset {
    pub const fn scale(self) -> u8 {
        match self {
            Self::Usd | Self::Cop => 2,
            _ => 6,
        }
    }
    pub const fn code(self) -> &'static str {
        match self {
            Self::Usd => "USD",
            Self::Cop => "COP",
            Self::UsdcEthereum => "USDC_ETHEREUM",
            Self::UsdtEthereum => "USDT_ETHEREUM",
            Self::UsdtTron => "USDT_TRON",
        }
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Amount {
    asset: Asset,
    units: u64,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MoneyError {
    InvalidEncoding,
    Mismatch,
    Overflow,
    Underflow,
    InvalidRate,
}
impl Amount {
    pub const fn new(asset: Asset, units: u64) -> Self {
        Self { asset, units }
    }
    pub const fn asset(self) -> Asset {
        self.asset
    }
    pub const fn units(self) -> u64 {
        self.units
    }
    pub fn parse(asset: Asset, value: &str) -> Result<Self, MoneyError> {
        if value.is_empty()
            || !value.bytes().all(|b| b.is_ascii_digit())
            || (value.len() > 1 && value.starts_with('0'))
        {
            return Err(MoneyError::InvalidEncoding);
        }
        Ok(Self::new(
            asset,
            value.parse().map_err(|_| MoneyError::Overflow)?,
        ))
    }
    pub fn checked_add(self, other: Self) -> Result<Self, MoneyError> {
        if self.asset != other.asset {
            return Err(MoneyError::Mismatch);
        }
        Ok(Self::new(
            self.asset,
            self.units
                .checked_add(other.units)
                .ok_or(MoneyError::Overflow)?,
        ))
    }
    pub fn checked_sub(self, other: Self) -> Result<Self, MoneyError> {
        if self.asset != other.asset {
            return Err(MoneyError::Mismatch);
        }
        Ok(Self::new(
            self.asset,
            self.units
                .checked_sub(other.units)
                .ok_or(MoneyError::Underflow)?,
        ))
    }
    pub fn fee(self, bps: u16) -> Result<Self, MoneyError> {
        if bps > 10_000 {
            return Err(MoneyError::InvalidRate);
        }
        self.ratio(self.asset, u64::from(bps), 10_000)
    }
    /// Explicit rational ratio in target minor units per source minor unit, half up.
    pub fn convert(
        self,
        target: Asset,
        numerator: u64,
        denominator: u64,
    ) -> Result<Self, MoneyError> {
        if numerator == 0 || denominator == 0 || self.asset == target {
            return Err(MoneyError::InvalidRate);
        }
        self.ratio(target, numerator, denominator)
    }
    fn ratio(self, target: Asset, n: u64, d: u64) -> Result<Self, MoneyError> {
        if d == 0 {
            return Err(MoneyError::InvalidRate);
        }
        let product = u128::from(self.units) * u128::from(n);
        let divisor = u128::from(d);
        let quotient = product / divisor;
        let remainder = product % divisor;
        let rounded = quotient + u128::from(remainder * 2 >= divisor);
        Ok(Self::new(
            target,
            u64::try_from(rounded).map_err(|_| MoneyError::Overflow)?,
        ))
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn a(u: u64) -> Amount {
        Amount::new(Asset::Usd, u)
    }
    #[test]
    fn scales() {
        assert_eq!(Asset::Cop.scale(), 2);
        assert_eq!(Asset::UsdtTron.scale(), 6);
        assert_ne!(Asset::UsdtTron.code(), Asset::UsdtEthereum.code());
    }
    #[test]
    fn canonical() {
        for x in ["", "00", "01", "+1", "-1", "1.0", " 1", "١"] {
            assert_eq!(
                Amount::parse(Asset::Usd, x),
                Err(MoneyError::InvalidEncoding)
            );
        }
        assert_eq!(
            Amount::parse(Asset::Usd, "18446744073709551615"),
            Ok(a(u64::MAX))
        );
        assert_eq!(
            Amount::parse(Asset::Usd, "18446744073709551616"),
            Err(MoneyError::Overflow)
        );
    }
    #[test]
    fn networks() {
        assert_eq!(
            Amount::new(Asset::UsdtTron, 1).checked_add(Amount::new(Asset::UsdtEthereum, 1)),
            Err(MoneyError::Mismatch)
        );
    }
    #[test]
    fn bounds() {
        assert_eq!(a(u64::MAX).checked_add(a(1)), Err(MoneyError::Overflow));
        assert_eq!(a(0).checked_sub(a(1)), Err(MoneyError::Underflow));
    }
    #[test]
    fn exact_fee() {
        assert_eq!(a(100_000_000).fee(160), Ok(a(1_600_000)));
        assert_eq!(a(50).fee(100), Ok(a(1)));
        assert_eq!(a(49).fee(100), Ok(a(0)));
        assert_eq!(a(u64::MAX).fee(10_000), Ok(a(u64::MAX)));
        assert_eq!(a(1).fee(10_001), Err(MoneyError::InvalidRate));
    }
    #[test]
    fn ratio() {
        assert_eq!(
            a(100).convert(Asset::Cop, 4000, 1),
            Ok(Amount::new(Asset::Cop, 400_000))
        );
        assert_eq!(
            a(1).convert(Asset::Cop, 1, 2),
            Ok(Amount::new(Asset::Cop, 1))
        );
        assert_eq!(
            a(u64::MAX).convert(Asset::Cop, u64::MAX, 1),
            Err(MoneyError::Overflow)
        );
        assert_eq!(a(1).convert(Asset::Cop, 1, 0), Err(MoneyError::InvalidRate));
    }
    #[test]
    fn property_fee_monotonic_and_bounded() {
        for units in [0, 1, 49, 50, 100, 999, 100_000_000, u64::MAX] {
            let mut previous = 0;
            for bps in 0..=10_000 {
                let fee = a(units).fee(bps).unwrap().units();
                assert!(fee >= previous && fee <= units);
                previous = fee;
            }
        }
    }
}

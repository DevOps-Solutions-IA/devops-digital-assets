//! Versioned laboratory projections, never a legal tax determination.
use super::money::{Amount, Asset, MoneyError};
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PolicyError {
    Invalid,
    Overlap,
    Missing,
    Money(MoneyError),
}
impl From<MoneyError> for PolicyError {
    fn from(e: MoneyError) -> Self {
        Self::Money(e)
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TaxPolicy {
    pub version: u32,
    pub effective_from: u64,
    pub effective_until: u64,
    pub vat_bps: u16,
    pub local_tax_bps: u16,
    pub debit_tax_bps: u16,
    pub income_tax_bps: u16,
}
#[derive(Default)]
pub struct PolicySchedule {
    policies: Vec<TaxPolicy>,
}
impl PolicySchedule {
    pub fn add(&mut self, p: TaxPolicy) -> Result<(), PolicyError> {
        if p.version == 0
            || p.effective_until <= p.effective_from
            || [
                p.vat_bps,
                p.local_tax_bps,
                p.debit_tax_bps,
                p.income_tax_bps,
            ]
            .iter()
            .any(|x| *x > 10_000)
        {
            return Err(PolicyError::Invalid);
        }
        if self.policies.iter().any(|q| {
            q.version == p.version
                || p.effective_from < q.effective_until && q.effective_from < p.effective_until
        }) {
            return Err(PolicyError::Overlap);
        }
        self.policies.push(p);
        Ok(())
    }
    pub fn at(&self, epoch: u64) -> Result<TaxPolicy, PolicyError> {
        self.policies
            .iter()
            .copied()
            .find(|p| p.effective_from <= epoch && epoch < p.effective_until)
            .ok_or(PolicyError::Missing)
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Inputs {
    pub external_principal: Amount,
    pub earned_fee: Amount,
    pub own_execution_cost: Amount,
    pub own_operating_cost: Amount,
    pub taxable_own_debits: Amount,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Projection {
    pub version: u32,
    pub external_principal: Amount,
    pub own_revenue: Amount,
    pub vat_collected: Amount,
    pub local_tax: Amount,
    pub debit_tax: Amount,
    pub projected_income_tax: Amount,
    pub pre_tax_minor: i128,
    pub net_minor: i128,
    pub asset: Asset,
}
/// Illustrative assumptions: VAT charged separately, local tax on own fee,
/// debit tax only on specified own debits, income tax on positive modeled profit.
/// No statutory deduction, credit, export status or eligibility is inferred.
pub fn project(
    schedule: &PolicySchedule,
    epoch: u64,
    i: Inputs,
) -> Result<Projection, PolicyError> {
    let p = schedule.at(epoch)?;
    let asset = i.earned_fee.asset();
    if !matches!(asset, Asset::Usd | Asset::Cop)
        || [
            i.external_principal,
            i.own_execution_cost,
            i.own_operating_cost,
            i.taxable_own_debits,
        ]
        .iter()
        .any(|a| a.asset() != asset)
    {
        return Err(PolicyError::Invalid);
    }
    let vat = i.earned_fee.fee(p.vat_bps)?;
    let local = i.earned_fee.fee(p.local_tax_bps)?;
    let debit = i.taxable_own_debits.fee(p.debit_tax_bps)?;
    let pre = i128::from(i.earned_fee.units())
        - i128::from(i.own_execution_cost.units())
        - i128::from(i.own_operating_cost.units())
        - i128::from(local.units())
        - i128::from(debit.units());
    let taxable = Amount::new(
        asset,
        u64::try_from(pre.max(0)).map_err(|_| PolicyError::Invalid)?,
    );
    let income = taxable.fee(p.income_tax_bps)?;
    Ok(Projection {
        version: p.version,
        external_principal: i.external_principal,
        own_revenue: i.earned_fee,
        vat_collected: vat,
        local_tax: local,
        debit_tax: debit,
        projected_income_tax: income,
        pre_tax_minor: pre,
        net_minor: pre - i128::from(income.units()),
        asset,
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    fn a(n: u64) -> Amount {
        Amount::new(Asset::Usd, n)
    }
    fn p(v: u32, from: u64, until: u64) -> TaxPolicy {
        TaxPolicy {
            version: v,
            effective_from: from,
            effective_until: until,
            vat_bps: 1900,
            local_tax_bps: 100,
            debit_tax_bps: 40,
            income_tax_bps: 3500,
        }
    }
    fn input() -> Inputs {
        Inputs {
            external_principal: a(100_000_000),
            earned_fee: a(2_100_000),
            own_execution_cost: a(160_000),
            own_operating_cost: a(100_000),
            taxable_own_debits: a(2_100_000),
        }
    }
    #[test]
    fn principal_never_tax_base() {
        let mut s = PolicySchedule::default();
        s.add(p(1, 10, 20)).unwrap();
        let i = input();
        let x = project(&s, 15, i).unwrap();
        assert_eq!(x.own_revenue, a(2_100_000));
        assert_eq!(x.vat_collected, a(399_000));
        assert_eq!(x.local_tax, a(21_000));
        assert_eq!(x.debit_tax, a(8400));
        assert_eq!(x.pre_tax_minor, 1_810_600);
        assert_eq!(x.projected_income_tax, a(633_710));
        assert_eq!(x.net_minor, 1_176_890);
        let mut j = i;
        j.external_principal = a(u64::MAX);
        assert_eq!(project(&s, 15, j).unwrap().net_minor, x.net_minor);
    }
    #[test]
    fn version_boundaries_and_overlap() {
        let mut s = PolicySchedule::default();
        s.add(p(1, 10, 20)).unwrap();
        s.add(p(2, 20, 30)).unwrap();
        assert_eq!(s.at(20).unwrap().version, 2);
        assert_eq!(s.at(30), Err(PolicyError::Missing));
        assert_eq!(s.add(p(3, 19, 21)), Err(PolicyError::Overlap));
        assert_eq!(s.add(p(1, 30, 40)), Err(PolicyError::Overlap));
    }
    #[test]
    fn loss_no_income_tax() {
        let mut s = PolicySchedule::default();
        s.add(p(1, 10, 20)).unwrap();
        let mut i = input();
        i.own_execution_cost = a(3_000_000);
        let x = project(&s, 15, i).unwrap();
        assert!(x.net_minor < 0);
        assert_eq!(x.projected_income_tax, a(0));
    }
    #[test]
    fn rejects_asset_and_rates() {
        let mut s = PolicySchedule::default();
        let mut v = p(1, 10, 20);
        v.vat_bps = 10001;
        assert_eq!(s.add(v), Err(PolicyError::Invalid));
        s.add(p(1, 10, 20)).unwrap();
        let mut i = input();
        i.taxable_own_debits = Amount::new(Asset::Cop, 1);
        assert_eq!(project(&s, 15, i), Err(PolicyError::Invalid));
    }
}

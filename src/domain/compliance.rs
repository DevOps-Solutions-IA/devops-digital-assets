//! B05 independent policy domain. Inputs are verified adapter observations, not customer declarations.
use super::money::Amount;
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Check {
    Clear,
    Adverse,
    Unknown,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Observation {
    pub result: Check,
    pub observed_at: u64,
    pub expires_at: u64,
}
impl Observation {
    fn clear_at(self, now: u64) -> bool {
        self.result == Check::Clear
            && self.observed_at <= now
            && now < self.expires_at
            && self.observed_at < self.expires_at
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Screening {
    pub organization: Observation,
    pub beneficiaries_complete: Observation,
    pub sanctions: Observation,
    pub source_of_funds: Observation,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Reason {
    Adverse,
    IncompleteOrStale,
    TenantMismatch,
    InvalidAmount,
    LimitExceeded,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Decision {
    Eligible,
    Blocked(Reason),
}
pub fn assess(
    expected_tenant: &str,
    evidence_tenant: &str,
    screening: Screening,
    amount: Amount,
    limit: Amount,
    now: u64,
) -> Decision {
    if expected_tenant.trim().is_empty() || expected_tenant != evidence_tenant {
        return Decision::Blocked(Reason::TenantMismatch);
    }
    if amount.units() == 0 || amount.asset() != limit.asset() {
        return Decision::Blocked(Reason::InvalidAmount);
    }
    let checks = [
        screening.organization,
        screening.beneficiaries_complete,
        screening.sanctions,
        screening.source_of_funds,
    ];
    if checks.iter().any(|c| c.result == Check::Adverse) {
        return Decision::Blocked(Reason::Adverse);
    }
    if checks.iter().any(|c| !c.clear_at(now)) {
        return Decision::Blocked(Reason::IncompleteOrStale);
    }
    if amount.units() > limit.units() {
        return Decision::Blocked(Reason::LimitExceeded);
    }
    Decision::Eligible
}
#[cfg(test)]
mod tests {
    use super::*;
    use crate::domain::money::Asset;
    fn clear() -> Observation {
        Observation {
            result: Check::Clear,
            observed_at: 10,
            expires_at: 30,
        }
    }
    fn screen() -> Screening {
        Screening {
            organization: clear(),
            beneficiaries_complete: clear(),
            sanctions: clear(),
            source_of_funds: clear(),
        }
    }
    fn a(n: u64) -> Amount {
        Amount::new(Asset::Usd, n)
    }
    #[test]
    fn eligible_only_complete_current() {
        assert_eq!(
            assess("a", "a", screen(), a(100), a(100), 20),
            Decision::Eligible
        );
    }
    #[test]
    fn adverse_sanctions() {
        let mut s = screen();
        s.sanctions.result = Check::Adverse;
        assert_eq!(
            assess("a", "a", s, a(1), a(2), 20),
            Decision::Blocked(Reason::Adverse)
        );
    }
    #[test]
    fn unknown_beneficiaries() {
        let mut s = screen();
        s.beneficiaries_complete.result = Check::Unknown;
        assert_eq!(
            assess("a", "a", s, a(1), a(2), 20),
            Decision::Blocked(Reason::IncompleteOrStale)
        );
    }
    #[test]
    fn stale_and_future() {
        for t in [9, 30, 31] {
            assert_eq!(
                assess("a", "a", screen(), a(1), a(2), t),
                Decision::Blocked(Reason::IncompleteOrStale)
            );
        }
    }
    #[test]
    fn tenant_and_limit() {
        assert_eq!(
            assess("a", "b", screen(), a(1), a(2), 20),
            Decision::Blocked(Reason::TenantMismatch)
        );
        assert_eq!(
            assess("a", "a", screen(), a(3), a(2), 20),
            Decision::Blocked(Reason::LimitExceeded)
        );
        assert_eq!(
            assess("a", "a", screen(), a(0), a(2), 20),
            Decision::Blocked(Reason::InvalidAmount)
        );
    }
}

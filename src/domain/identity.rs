//! Local authorization policy only. Does not authenticate tokens.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    ClientViewer,
    ClientOperator,
    ClientApprover,
    ComplianceReviewer,
    FinanceOperator,
    PlatformAuditor,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    ViewOwn,
    RequestQuote,
    ApproveOrder,
    ReviewCompliance,
    Reconcile,
    Audit,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Membership {
    pub subject: String,
    pub tenant: String,
    pub role: Role,
    pub active: bool,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Denial {
    InvalidContext,
    Inactive,
    CrossTenant,
    MfaRequired,
    Forbidden,
    SelfApproval,
}
impl Membership {
    /// Input must come from a trusted identity adapter, never from a request body.
    pub fn authorize(
        &self,
        target_tenant: &str,
        action: Action,
        mfa_verified: bool,
        initiated_by: Option<&str>,
    ) -> Result<(), Denial> {
        if self.subject.trim().is_empty()
            || self.tenant.trim().is_empty()
            || target_tenant.trim().is_empty()
        {
            return Err(Denial::InvalidContext);
        }
        if !self.active {
            return Err(Denial::Inactive);
        }
        if self.tenant != target_tenant {
            return Err(Denial::CrossTenant);
        }
        let allowed = matches!(
            (self.role, action),
            (
                Role::ClientViewer | Role::ClientOperator | Role::ClientApprover,
                Action::ViewOwn
            ) | (Role::ClientOperator, Action::RequestQuote)
                | (Role::ClientApprover, Action::ApproveOrder)
                | (Role::ComplianceReviewer, Action::ReviewCompliance)
                | (Role::FinanceOperator, Action::Reconcile)
                | (Role::PlatformAuditor, Action::Audit)
        );
        if !allowed {
            return Err(Denial::Forbidden);
        }
        if matches!(
            action,
            Action::ApproveOrder | Action::ReviewCompliance | Action::Reconcile | Action::Audit
        ) && !mfa_verified
        {
            return Err(Denial::MfaRequired);
        }
        if action == Action::ApproveOrder {
            let initiator = initiated_by
                .filter(|x| !x.trim().is_empty())
                .ok_or(Denial::InvalidContext)?;
            if initiator == self.subject {
                return Err(Denial::SelfApproval);
            }
        }
        Ok(())
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn m(role: Role) -> Membership {
        Membership {
            subject: "s1".into(),
            tenant: "a".into(),
            role,
            active: true,
        }
    }
    #[test]
    fn correct_scope() {
        assert_eq!(
            m(Role::ClientOperator).authorize("a", Action::RequestQuote, false, None),
            Ok(())
        );
    }
    #[test]
    fn cross_tenant() {
        assert_eq!(
            m(Role::PlatformAuditor).authorize("b", Action::Audit, true, None),
            Err(Denial::CrossTenant)
        );
    }
    #[test]
    fn wrong_role() {
        assert_eq!(
            m(Role::ClientViewer).authorize("a", Action::Reconcile, true, None),
            Err(Denial::Forbidden)
        );
    }
    #[test]
    fn inactive() {
        let mut x = m(Role::ClientOperator);
        x.active = false;
        assert_eq!(
            x.authorize("a", Action::ViewOwn, true, None),
            Err(Denial::Inactive)
        );
    }
    #[test]
    fn privileged_mfa() {
        assert_eq!(
            m(Role::FinanceOperator).authorize("a", Action::Reconcile, false, None),
            Err(Denial::MfaRequired)
        );
    }
    #[test]
    fn dual_control() {
        let x = m(Role::ClientApprover);
        assert_eq!(
            x.authorize("a", Action::ApproveOrder, true, Some("s1")),
            Err(Denial::SelfApproval)
        );
        assert_eq!(
            x.authorize("a", Action::ApproveOrder, true, None),
            Err(Denial::InvalidContext)
        );
        assert_eq!(
            x.authorize("a", Action::ApproveOrder, true, Some("s2")),
            Ok(())
        );
    }
}

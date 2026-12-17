use digital_assets_lab::adapters::{
    login_attempt::{LoginAttempt, LoginError, SessionBroker},
    oidc::PinnedIssuer,
    postgres_ledger::ScopedLedger,
};
use serde_json::Value;
use std::{path::PathBuf, process::Command};
#[test]
#[ignore = "requires isolated PostgreSQL and ephemeral signed fixture"]
fn signed_identity_to_persistent_session() {
    let path = PathBuf::from(std::env::var("DDA_LAB_SOCKET").unwrap());
    let mut broker = SessionBroker::connect_local(&path, "lab_oidc_broker", 55484).unwrap();
    let a = LoginAttempt::new().unwrap();
    let issuer = "https://issuer.local.invalid";
    broker.begin(&a, "a", issuer).unwrap();
    let output = Command::new("python3")
        .args(["scripts/synthetic_id_token.py", a.nonce()])
        .output()
        .unwrap();
    assert!(output.status.success());
    let f: Value = serde_json::from_slice(&output.stdout).unwrap();
    let s = |k: &str| f[k].as_str().unwrap();
    let pinned =
        PinnedIssuer::new(issuer, "dda-local-client", "local-test-key", s("n"), s("e")).unwrap();
    assert_eq!(
        broker.finish(&a, "wrong-state", s("token"), &pinned),
        Err(LoginError::Invalid)
    );
    assert_eq!(
        broker.finish(&a, a.state(), s("bad_subject"), &pinned),
        Err(LoginError::Denied)
    );
    let session = broker.finish(&a, a.state(), s("token"), &pinned).unwrap();
    assert_eq!(
        broker.finish(&a, a.state(), s("token"), &pinned),
        Err(LoginError::Denied)
    );
    let mut finance = ScopedLedger::connect_local(&path, "lab_fin_a", "postgres", 55484).unwrap();
    assert!(finance.pending(&session, 10).is_ok());
    let mut other = ScopedLedger::connect_local(&path, "lab_fin_b", "postgres", 55484).unwrap();
    assert!(other.pending(&session, 10).is_err());
    let mut auditor = ScopedLedger::connect_local(&path, "lab_audit_a", "postgres", 55484).unwrap();
    assert!(auditor.journals(&session, 0, 10).is_err());
    println!(
        "PASS: signed synthetic identity -> persistent scoped session; wrong state, unknown subject, replay, tenant and role denied"
    );
}

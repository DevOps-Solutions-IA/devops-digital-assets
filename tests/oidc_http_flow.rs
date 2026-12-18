use digital_assets_lab::adapters::{
    login_attempt::{LoginAttempt, LoginError, SessionBroker},
    oidc::PinnedIssuer,
    postgres_ledger::ScopedLedger,
};
use serde_json::Value;
use std::{path::PathBuf, process::Command};
#[test]
#[ignore = "requires isolated real OIDC issuer and PostgreSQL"]
fn code_exchange_to_persistent_session() {
    let path = PathBuf::from(std::env::var("DDA_LAB_SOCKET").unwrap());
    let mut broker = SessionBroker::connect_local(&path, "lab_oidc_broker", 55488).unwrap();
    for elevated in [false, true] {
        let a = LoginAttempt::new().unwrap();
        let issuer = "http://127.0.0.1:55486";
        broker.begin(&a, "a", issuer).unwrap();
        let out = Command::new("python3")
            .env("DDA_MFA", if elevated { "1" } else { "0" })
            .args([
                "scripts/local_oidc_exchange.py",
                a.state(),
                a.nonce(),
                a.verifier(),
                &a.challenge().unwrap(),
            ])
            .output()
            .unwrap();
        assert!(
            out.status.success(),
            "HTTP exchange failed (details suppressed)"
        );
        let f: Value = serde_json::from_slice(&out.stdout).unwrap();
        let s = |k: &str| f[k].as_str().unwrap();
        let pinned =
            PinnedIssuer::new(issuer, "dda-local-client", s("kid"), s("n"), s("e")).unwrap();
        let session = broker.finish(&a, s("state"), s("token"), &pinned).unwrap();
        assert_eq!(
            broker.finish(&a, s("state"), s("token"), &pinned),
            Err(LoginError::Denied)
        );
        let mut finance =
            ScopedLedger::connect_local(&path, "lab_fin_a", "postgres", 55488).unwrap();
        if elevated {
            assert!(finance.pending(&session, 10).is_ok());
        } else {
            assert!(finance.pending(&session, 10).is_err());
        }
    }
    println!(
        "PASS: real local discovery, JWKS, authorization code, PKCE wrong verifier and replay denied, signed token bound to PostgreSQL; password alone denied, Chromium possession challenge plus password admitted"
    );
}

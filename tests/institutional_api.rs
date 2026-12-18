use digital_assets_lab::adapters::{
    login_attempt::{LoginAttempt, SessionBroker},
    oidc::PinnedIssuer,
};
use serde_json::Value;
use std::{path::PathBuf, process::Command};
#[test]
#[ignore = "isolated B16 PostgreSQL and OIDC/HTTP laboratory"]
fn institutional_oidc_http() {
    let path = PathBuf::from(std::env::var("DDA_LAB_SOCKET").unwrap());
    use digital_assets_lab::{
        adapters::policy_store::{ModelInput, PolicyStore},
        domain::acceptance_model::Observation,
    };
    let mut store = PolicyStore::connect_local(&path, 55493, "lab_fin_a").unwrap();
    let input = ModelInput {
        version: 1,
        cutoff: 30,
        rates: vec![160, 210],
        minimum_samples: 2,
        training: (1..=26)
            .map(|id| Observation {
                id,
                epoch: id,
                fee_bps: if id <= 8 { 160 } else { 210 },
                accepted: id <= 24,
            })
            .collect(),
        holdout: vec![
            Observation {
                id: 27,
                epoch: 31,
                fee_bps: 160,
                accepted: true,
            },
            Observation {
                id: 28,
                epoch: 32,
                fee_bps: 210,
                accepted: false,
            },
        ],
    };
    assert!(
        store
            .save_model("00000000-0000-0000-0000-000000000001", input)
            .unwrap()
    );
    println!("PASS versioned B15 model persisted for HTTP RFQ");
    let mut broker = SessionBroker::connect_local(&path, "lab_oidc_broker", 55493).unwrap();
    let issuer = "http://127.0.0.1:55486";
    let a = LoginAttempt::new().unwrap();
    broker.begin(&a, "a", issuer).unwrap();
    let out = Command::new("python3")
        .env("DDA_MFA", "1")
        .args([
            "scripts/local_oidc_exchange.py",
            a.state(),
            a.nonce(),
            a.verifier(),
            &a.challenge().unwrap(),
        ])
        .output()
        .unwrap();
    assert!(out.status.success(), "local OIDC exchange failed");
    let f: Value = serde_json::from_slice(&out.stdout).unwrap();
    let s = |k: &str| f[k].as_str().unwrap();
    let pin = PinnedIssuer::new(issuer, "dda-local-client", s("kid"), s("n"), s("e")).unwrap();
    let session = broker.finish(&a, s("state"), s("token"), &pin).unwrap();
    let status = Command::new("python3")
        .env("DDA_API_SESSION", session)
        .arg("scripts/test_institutional_http.py")
        .status()
        .unwrap();
    assert!(status.success());
}

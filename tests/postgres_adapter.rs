use digital_assets_lab::{
    adapters::postgres_ledger::{AdapterError, Line, ScopedLedger, Side},
    domain::money::{Amount, Asset},
};
use std::path::PathBuf;
const A: &str = "00000000-0000-0000-0000-000000000001";
const B: &str = "00000000-0000-0000-0000-000000000002";
const AUD: &str = "00000000-0000-0000-0000-000000000003";
#[test]
#[ignore = "Requires isolated PostgreSQL fixture; run scripts/test_rust_postgres.sh"]
fn restricted_real_connection() {
    let socket = PathBuf::from(std::env::var("DDA_LAB_SOCKET").expect("isolated fixture"));
    let mut f = ScopedLedger::connect_local(&socket, "lab_fin_a", "postgres", 55483).unwrap();
    let lines = vec![
        Line {
            account: "fee_receivable".into(),
            amount: Amount::new(Asset::Usd, 19_400),
            side: Side::Debit,
        },
        Line {
            account: "fee_revenue".into(),
            amount: Amount::new(Asset::Usd, 19_400),
            side: Side::Credit,
        },
    ];
    let j = f.post(A, "rust-adapter", &lines, None).unwrap();
    assert_eq!(f.post(A, "rust-adapter", &lines, None), Ok(j));
    assert_eq!(
        f.post(B, "wrong-tenant", &lines, None),
        Err(AdapterError::Denied)
    );
    assert_eq!(
        f.post(
            "00000000-0000-0000-0000-000000000006",
            "revoked",
            &lines,
            None
        ),
        Err(AdapterError::Denied)
    );
    let e = f
        .pending(A, 100)
        .unwrap()
        .into_iter()
        .find(|(_, id)| *id == j)
        .unwrap()
        .0;
    assert_eq!(f.receipt(A, e), Ok(true));
    assert_eq!(f.receipt(A, e), Ok(false));
    assert!(!f.pending(A, 100).unwrap().iter().any(|(id, _)| *id == e));
    let mut audit = ScopedLedger::connect_local(&socket, "lab_audit_a", "postgres", 55483).unwrap();
    assert!(audit.journals(AUD, 0, 100).unwrap().contains(&j));
    assert_eq!(
        audit.post(AUD, "denied", &lines, None),
        Err(AdapterError::Denied)
    );
    let mut other = ScopedLedger::connect_local(&socket, "lab_fin_b", "postgres", 55483).unwrap();
    assert_eq!(other.pending(A, 100), Err(AdapterError::Denied));
    assert!(
        !other
            .pending(B, 100)
            .unwrap()
            .iter()
            .any(|(_, id)| *id == j)
    );
    println!(
        "PASS: actual Rust socket connections, typed amount, replay, revoked and cross-tenant denial, scoped audit and receipt"
    );
}

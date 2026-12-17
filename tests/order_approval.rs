#[path = "common/rfq.rs"]
mod rfq;
use digital_assets_lab::adapters::quote_store::QuoteStore;
use postgres::{Client, Config, NoTls};
use std::{
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};
fn lab_port() -> u16 {
    std::env::var("DDA_ORDER_LAB_PORT")
        .map(|p| p.parse().unwrap())
        .unwrap_or(55489)
}
fn connect(p: &Path, role: &str) -> Client {
    let mut c = Config::new();
    c.host_path(p)
        .port(lab_port())
        .user(role)
        .dbname("postgres");
    c.connect(NoTls).unwrap()
}
const OP: &str = "00000000-0000-0000-0000-000000000011";
const AP: &str = "00000000-0000-0000-0000-000000000012";
const OTHER: &str = "00000000-0000-0000-0000-000000000013";
const NO_MFA: &str = "00000000-0000-0000-0000-000000000014";
#[test]
#[ignore = "isolated PostgreSQL fixture"]
fn selected_quote_dual_approval_outbox() {
    let path = PathBuf::from(std::env::var("DDA_LAB_SOCKET").unwrap());
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let sel = rfq::selected_route(now, "lab-rfq-1");
    let mut store = QuoteStore::connect_local(&path, lab_port()).unwrap();
    let hash = store
        .publish("order-q1", "order-case", "lab-wallet", &sel)
        .unwrap();
    let hash2 = store
        .publish("order-q2", "order-case", "lab-wallet", &sel)
        .unwrap();
    assert_ne!(hash, hash2);
    assert!(
        store
            .publish("order-q1", "order-case", "lab-wallet", &sel)
            .is_err()
    );
    let mut op = connect(&path, "lab_client_op");
    let mut ap = connect(&path, "lab_client_approver");
    let mut other = connect(&path, "lab_client_other");
    let accept = "SELECT orders.accept_quote($1::text::uuid,$2,$3)";
    let approve = "SELECT orders.approve_quote($1::text::uuid,$2,$3,$4)";
    assert!(
        ap.query_one(approve, &[&AP, &"order-q1", &hash, &"key1"])
            .is_err()
    );
    assert!(op.query_one(accept, &[&OP, &"order-q1", &hash2]).is_err());
    assert!(
        op.query_one(accept, &[&OP, &"order-q1", &hash])
            .unwrap()
            .get::<_, bool>(0)
    );
    assert!(
        !op.query_one(accept, &[&OP, &"order-q1", &hash])
            .unwrap()
            .get::<_, bool>(0)
    );
    assert!(
        op.query_one(approve, &[&OP, &"order-q1", &hash, &"key1"])
            .is_err()
    );
    assert!(
        other
            .query_one(approve, &[&OTHER, &"order-q1", &hash, &"key1"])
            .is_err()
    );
    assert!(
        ap.query_one(approve, &[&NO_MFA, &"order-q1", &hash, &"key1"])
            .is_err()
    );
    let order: i64 = ap
        .query_one(approve, &[&AP, &"order-q1", &hash, &"key1"])
        .unwrap()
        .get(0);
    assert_eq!(
        ap.query_one(approve, &[&AP, &"order-q1", &hash, &"key1"])
            .unwrap()
            .get::<_, i64>(0),
        order
    );
    assert!(
        ap.query_one(approve, &[&AP, &"order-q1", &hash, &"key-other"])
            .is_err()
    );
    assert!(
        op.query_one(accept, &[&OP, &"order-q2", &hash2])
            .unwrap()
            .get::<_, bool>(0)
    );
    assert!(
        ap.query_one(approve, &[&AP, &"order-q2", &hash2, &"key1"])
            .is_err()
    );
    let mut source = connect(&path, "lab_source_a");
    source.query_one("SELECT compliance.record_synthetic('order-case','{\"organization\":\"CLEAR\",\"beneficiaries\":\"UNKNOWN\",\"sanctions\":\"CLEAR\",\"source_of_funds\":\"CLEAR\"}'::jsonb,'USD','100000000',clock_timestamp(),clock_timestamp()+interval '1 hour')",&[]).unwrap();
    assert!(
        ap.query_one(approve, &[&AP, &"order-q2", &hash2, &"key2"])
            .is_err()
    );
    assert!(
        op.query_one("SELECT count(*) FROM orders.quote_terms", &[])
            .is_err()
    );
    println!(
        "PASS: selected RFQ -> immutable quote digest -> distinct scoped acceptance and approval; wrong digest, cross tenant, missing MFA, replay conflict and superseded compliance denied"
    );
}

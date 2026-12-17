#[path = "common/rfq.rs"]
mod rfq;
use aws_lc_rs::{
    hmac,
    rand::SystemRandom,
    signature::{Ed25519KeyPair, KeyPair},
};
use digital_assets_lab::adapters::quote_store::QuoteStore;
use digital_assets_lab::{
    adapters::settlement_store::{BankStore, WalletStore, proof_message},
    domain::{
        fiat::{BankState, Observation},
        money::{Amount, Asset},
        wallet::Intent,
    },
};
use postgres::{Client, Config, NoTls};
use std::{
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};
const FIN: &str = "00000000-0000-0000-0000-000000000001";
const OP: &str = "00000000-0000-0000-0000-000000000011";
const AP: &str = "00000000-0000-0000-0000-000000000012";
fn conn(p: &Path, role: &str) -> Client {
    let mut c = Config::new();
    c.host_path(p).port(55490).user(role).dbname("postgres");
    c.connect(NoTls).unwrap()
}
fn tag(o: &Observation) -> Vec<u8> {
    let state = match o.status {
        BankState::Pending => "Pending",
        BankState::Confirmed => "Confirmed",
        BankState::Failed => "Failed",
        BankState::Reversed => "Reversed",
    };
    let wire = format!(
        "{{\"schema\":\"DDA_SYNTHETIC_COBRE_V1\",\"tenant\":\"{}\",\"reference\":\"{}\",\"event\":\"{}\",\"sequence\":{},\"asset\":\"USD\",\"minor_units\":\"{}\",\"observed_at\":{},\"status\":\"{}\"}}",
        o.tenant,
        o.reference,
        o.event_id,
        o.sequence,
        o.principal.units(),
        o.observed_at,
        state
    );
    hmac::sign(
        &hmac::Key::new(hmac::HMAC_SHA256, &[7; 32]),
        wire.as_bytes(),
    )
    .as_ref()
    .to_vec()
}
#[test]
#[ignore = "isolated PostgreSQL synthetic flow"]
fn durable_funding_proof_unknown_final_reorg() {
    let p = PathBuf::from(std::env::var("DDA_LAB_SOCKET").unwrap());
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let mut admin = conn(&p, &std::env::var("DDA_LAB_ADMIN").unwrap());
    let key = Ed25519KeyPair::from_pkcs8(
        Ed25519KeyPair::generate_pkcs8(&SystemRandom::new())
            .unwrap()
            .as_ref(),
    )
    .unwrap();
    admin
        .execute(
            "INSERT INTO settlement.wallet VALUES('a','lab-wallet','USDT_TRON',$1)",
            &[&key.public_key().as_ref()],
        )
        .unwrap();
    let mut op = conn(&p, "lab_client_op");
    let mut ap = conn(&p, "lab_client_approver");
    let mut quote = QuoteStore::connect_local(&p, 55490).unwrap();
    let hash = quote
        .publish(
            "settle-q",
            "order-case",
            "lab-wallet",
            &rfq::selected_route(now, "settle-rfq"),
        )
        .unwrap();
    op.query_one(
        "SELECT orders.accept_quote($1::text::uuid,'settle-q',$2)",
        &[&OP, &hash],
    )
    .unwrap();
    let order: i64 = ap
        .query_one(
            "SELECT orders.approve_quote($1::text::uuid,'settle-q',$2,'settle-key')",
            &[&AP, &hash],
        )
        .unwrap()
        .get(0);
    let mut fin = conn(&p, "lab_fin_a");
    let submit = "SELECT settlement.submit_simulation($1::text::uuid,$2,$3)";
    let reconcile = "SELECT settlement.reconcile_simulation($1::text::uuid,$2)";
    assert!(
        fin.query_one(submit, &[&FIN, &order, &"attempt-a"])
            .is_err()
    );
    let intent = Intent {
        tenant: "a".into(),
        wallet: "lab-wallet".into(),
        quote: "settle-q".into(),
        nonce: "nonce-a".into(),
        delivery: Amount::new(Asset::UsdtTron, 1_000_000_000_000),
        expires_at: now + 200,
    };
    let sig = key.sign(&proof_message(&intent, &hash).unwrap());
    let mut wallet = WalletStore::connect_local(&p, 55490).unwrap();
    assert!(wallet.record(order, &intent, &hash, &[0; 64]).is_err());
    assert!(wallet.record(order, &intent, &hash, sig.as_ref()).unwrap());
    drop(wallet);
    let mut wallet = WalletStore::connect_local(&p, 55490).unwrap();
    assert!(!wallet.record(order, &intent, &hash, sig.as_ref()).unwrap());
    let mut bank = BankStore::connect_local(&p, 55490, &[7; 32]).unwrap();
    assert!(bank.bind(order, "bank-a").unwrap());
    assert!(!bank.bind(order, "bank-a").unwrap());
    assert!(bank.bind(order, "bank-other").is_err());
    let mut o = Observation {
        tenant: "a".into(),
        reference: "bank-a".into(),
        event_id: "bank-1".into(),
        sequence: 1,
        principal: Amount::new(Asset::Usd, 100_000_000),
        observed_at: now,
        status: BankState::Pending,
    };
    assert!(bank.record(&o, &[0; 32]).is_err());
    assert!(bank.record(&o, &tag(&o)).unwrap());
    assert!(
        fin.query_one(submit, &[&FIN, &order, &"attempt-a"])
            .is_err()
    );
    o.sequence = 2;
    o.event_id = "bank-2".into();
    o.status = BankState::Confirmed;
    assert!(bank.record(&o, &tag(&o)).unwrap());
    drop(bank);
    let mut bank = BankStore::connect_local(&p, 55490, &[7; 32]).unwrap();
    assert!(!bank.record(&o, &tag(&o)).unwrap());
    assert!(
        fin.query_one(submit, &[&FIN, &order, &"attempt-a"])
            .unwrap()
            .get::<_, bool>(0)
    );
    let mut sim = conn(&p, "lab_settler");
    let observe = "SELECT settlement.observe_simulation('attempt-a',$1,$2,$3,$4,$5,'lab-wallet')";
    assert!(
        sim.query_one(
            observe,
            &[
                &"prov-1",
                &1i64,
                &"UNKNOWN",
                &"USDT_ETHEREUM",
                &"1000000000000"
            ]
        )
        .is_err()
    );
    sim.query_one(
        observe,
        &[&"prov-1", &1i64, &"UNKNOWN", &"USDT_TRON", &"1000000000000"],
    )
    .unwrap();
    assert!(
        fin.query_one(submit, &[&FIN, &order, &"attempt-b"])
            .is_err()
    );
    assert!(fin.query_one(reconcile, &[&FIN, &order]).is_err());
    sim.query_one(
        observe,
        &[&"prov-2", &2i64, &"FINAL", &"USDT_TRON", &"1000000000000"],
    )
    .unwrap();
    let jid: i64 = fin.query_one(reconcile, &[&FIN, &order]).unwrap().get(0);
    assert_eq!(
        fin.query_one(reconcile, &[&FIN, &order])
            .unwrap()
            .get::<_, i64>(0),
        jid
    );
    assert_eq!(
        admin
            .query_one(
                "SELECT count(*) FROM ledger.posting WHERE journal_id=$1",
                &[&jid]
            )
            .unwrap()
            .get::<_, i64>(0),
        6
    );
    assert!(
        admin
            .query_one(
                "SELECT count(*)=1 FROM ledger.outbox WHERE journal_id=$1",
                &[&jid]
            )
            .unwrap()
            .get::<_, bool>(0)
    );
    assert!(admin.query_one("SELECT count(*)=1 FROM ledger.posting WHERE journal_id=$1 AND account_id='fee_revenue' AND units=2100000 AND asset='USD' AND side='C'",&[&jid]).unwrap().get::<_,bool>(0));
    assert!(admin.query_one("SELECT count(*)=1 FROM ledger.posting WHERE journal_id=$1 AND account_id='client_external' AND units=100000000 AND asset='USD'",&[&jid]).unwrap().get::<_,bool>(0));
    assert!(admin.query_one("SELECT count(*)=1 FROM settlement.reconciliation WHERE order_id=$1 AND journal_id=$2",&[&order,&jid]).unwrap().get::<_,bool>(0));
    sim.query_one(
        observe,
        &[&"prov-3", &3i64, &"REORG", &"USDT_TRON", &"1000000000000"],
    )
    .unwrap();
    assert!(fin.query_one(reconcile, &[&FIN, &order]).is_err());
    o.sequence = 3;
    o.event_id = "bank-3".into();
    o.status = BankState::Reversed;
    bank.record(&o, &tag(&o)).unwrap();
    assert!(
        admin
            .query_one(
                "SELECT count(*)=2 FROM settlement.exception_event WHERE order_id=$1",
                &[&order]
            )
            .unwrap()
            .get::<_, bool>(0)
    );
    assert!(
        fin.query_one("SELECT count(*) FROM settlement.bank_event", &[])
            .is_err()
    );
    assert!(
        admin
            .execute(
                "DELETE FROM settlement.wallet_proof WHERE order_id=$1",
                &[&order]
            )
            .is_err()
    );
    let mut verifier = conn(&p, "lab_wallet_verifier");
    assert!(
        verifier
            .query_one("SELECT settlement.revoke_wallet('lab-wallet')", &[])
            .unwrap()
            .get::<_, bool>(0)
    );
    assert!(
        !verifier
            .query_one("SELECT settlement.revoke_wallet('lab-wallet')", &[])
            .unwrap()
            .get::<_, bool>(0)
    );
    assert!(wallet.record(order, &intent, &hash, sig.as_ref()).is_err());
    assert!(admin.query_one("SELECT count(*)=1 FROM settlement.wallet_revocation WHERE tenant_id='a' AND wallet_ref='lab-wallet'",&[]).unwrap().get::<_,bool>(0));
    println!(
        "PASS: durable signature and HMAC; reconnect replay; funding/quote gate; uncertain no retry; final receipt, atomic ledger/outbox, reorg/reversal exceptions; zero real execution"
    );
}

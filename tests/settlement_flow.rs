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
    use digital_assets_lab::{
        adapters::policy_store::{ModelInput, PolicyStore},
        domain::acceptance_model::Observation as ModelObservation,
    };
    let mut policies = PolicyStore::connect_local(&p, 55490, "lab_fin_a").unwrap();
    let input = ModelInput {
        version: 1,
        cutoff: 30,
        rates: vec![160, 210],
        minimum_samples: 2,
        training: (1..=26)
            .map(|id| ModelObservation {
                id,
                epoch: id,
                fee_bps: if id <= 8 { 160 } else { 210 },
                accepted: id <= 24,
            })
            .collect(),
        holdout: vec![
            ModelObservation {
                id: 27,
                epoch: 31,
                fee_bps: 160,
                accepted: true,
            },
            ModelObservation {
                id: 28,
                epoch: 32,
                fee_bps: 210,
                accepted: false,
            },
        ],
    };
    assert!(policies.save_model(FIN, input).unwrap());
    drop(policies);
    let mut policies = PolicyStore::connect_local(&p, 55490, "lab_fin_a").unwrap();
    let (model, metrics) = policies.load_model(FIN, 1).unwrap();
    assert_eq!(metrics.observations, 2);
    let curve = model.curve().unwrap();
    println!("PASS stored model refit and holdout feed RFQ");
    let hash = quote
        .publish(
            "settle-q",
            "order-case",
            "lab-wallet",
            &rfq::with_curve(now, "settle-rfq", &curve),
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
    let finalize = "SELECT settlement.finalize_lab('attempt-a','prov-2',2,'USDT_TRON','1000000000000','lab-wallet',repeat('a',64),10,$1,$2)";
    for (tip, gas) in [(11i64, 100i64), (12, 0)] {
        assert_eq!(
            sim.query_one(finalize, &[&tip, &gas])
                .unwrap_err()
                .code()
                .unwrap()
                .code(),
            "23514"
        );
    }
    use std::{
        io::{BufRead, BufReader, Write},
        process::{Command, Stdio},
    };
    let mut chain = Command::new("python3")
        .arg("scripts/chain_lab.py")
        .arg(&hash)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let mut lines = BufReader::new(chain.stdout.take().unwrap()).lines();
    let receipt: serde_json::Value = serde_json::from_str(&lines.next().unwrap().unwrap()).unwrap();
    let block = receipt["block"].as_str().unwrap();
    let gas = receipt["gas"].as_i64().unwrap();
    let height = receipt["height"].as_i64().unwrap();
    let tip = receipt["tip"].as_i64().unwrap();
    let live_lab = "SELECT settlement.finalize_lab('attempt-a','prov-2',2,'USDT_TRON','1000000000000','lab-wallet',$1,$2,$3,$4)";
    for fresh in [true, false] {
        assert_eq!(
            sim.query_one(live_lab, &[&block, &height, &tip, &gas])
                .unwrap()
                .get::<_, bool>(0),
            fresh
        );
    }
    assert!(
        sim.query_one(live_lab, &[&block, &height, &tip, &(gas + 1)])
            .is_err()
    );
    println!("PASS Anvil zero-value commitment {receipt}");
    let mut statement = conn(&p, "lab_bank_statement");
    let mut provider = conn(&p, "lab_provider_statement");
    let bank_line = "SELECT settlement.attest_line('bank-a','USD','100000000','FIAT',$1)";
    let provider_line =
        "SELECT settlement.attest_line('attempt-a','USDT_TRON','1000000000000','lab-wallet',$1)";
    assert!(
        statement
            .query_one("SELECT count(*) FROM settlement.bank_event", &[])
            .is_err()
    );
    assert!(fin.query_one(bank_line, &[&"CONFIRMED"]).is_err());
    assert!(statement.query_one(provider_line, &[&"FINAL"]).is_err());
    for fresh in [true, false] {
        assert_eq!(
            statement
                .query_one(bank_line, &[&"CONFIRMED"])
                .unwrap()
                .get::<_, bool>(0),
            fresh
        );
    }
    assert_eq!(
        fin.query_one(reconcile, &[&FIN, &order])
            .unwrap_err()
            .code()
            .unwrap()
            .code(),
        "23514"
    );
    let mut reviewer = conn(&p, "lab_review_a");
    let wrong = "SELECT settlement.attest_line('attempt-a','USDT_TRON','1','lab-wallet','FINAL')";
    provider.query_one(wrong, &[]).unwrap();
    assert!(provider.query_one(provider_line, &[&"FINAL"]).is_err());
    let correction =
        "SELECT settlement.correct_line('attempt-a','FINAL','USDT_TRON',$1,'lab-wallet')";
    assert!(provider.query_one(correction, &[&"2"]).is_err());
    assert!(
        statement
            .query_one(correction, &[&"1000000000000"])
            .is_err()
    );
    for fresh in [true, false] {
        assert_eq!(
            provider
                .query_one(correction, &[&"1000000000000"])
                .unwrap()
                .get::<_, bool>(0),
            fresh
        );
    }
    assert_eq!(
        fin.query_one(reconcile, &[&FIN, &order])
            .unwrap_err()
            .code()
            .unwrap()
            .code(),
        "23514"
    );
    let admit = "SELECT settlement.review_line('00000000-0000-0000-0000-000000000008',$1,'PROVIDER','FINAL')";
    assert!(fin.query_one(admit, &[&order]).is_err());
    for fresh in [true, false] {
        assert_eq!(
            reviewer
                .query_one(admit, &[&order])
                .unwrap()
                .get::<_, bool>(0),
            fresh
        );
    }
    assert!(admin.query_one("SELECT units=1 FROM settlement.statement_line WHERE order_id=$1 AND status='FINAL'",&[&order]).unwrap().get::<_,bool>(0));
    println!(
        "PASS append-only correction retains mismatch, requires source and scoped compliance admission"
    );
    println!(
        "PASS separate bank and provider statement roles, missing feed denied, replay and conflict checked"
    );
    // Missing policy must roll back journal, reconciliation and outbox together.
    let missing = fin.query_one(reconcile, &[&FIN, &order]).unwrap_err();
    assert_eq!(missing.code().unwrap().code(), "P0002");
    assert!(admin.query_one("SELECT NOT EXISTS(SELECT 1 FROM ledger.journal WHERE idempotency_key LIKE 'lab-reconcile-%')", &[]).unwrap().get::<_,bool>(0));
    fin.query_one(
        "SELECT financial_policy.add_tax($1::text::uuid,1,0,4102444800,1900,100,40,3500)",
        &[&FIN],
    )
    .unwrap();
    let mut auditor = conn(&p, "lab_audit_a");
    let audit =
        "SELECT orders.read_route_evidence('00000000-0000-0000-0000-000000000003','settle-q')";
    let stored: serde_json::Value = auditor.query_one(audit, &[]).unwrap().get(0);
    assert_eq!(stored["terms_hash"], hash);
    use digital_assets_lab::domain::routing::{LabProvider, Selection, TrustedSyntheticSources};
    let mut trust = TrustedSyntheticSources::new();
    trust.add(LabProvider::Hashflow, &[7; 32]).unwrap();
    assert_eq!(
        Selection::replay_document(&trust, &stored["document"]).unwrap(),
        rfq::selected_route(now, "settle-rfq")
    );
    println!("PASS stored RFQ replay and rollback on missing fiscal policy");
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
    writeln!(chain.stdin.take().unwrap(), "reorg").unwrap();
    assert_eq!(lines.next().unwrap().unwrap(), "REMOVED");
    assert!(chain.wait().unwrap().success());
    println!("PASS local chain replacement removed original receipt after reconciliation");
    provider.query_one(provider_line, &[&"REORG"]).unwrap();
    let status: String = ap
        .query_one(
            "SELECT orders.client_status($1::text::uuid,$2)->>'status'",
            &[&AP, &order],
        )
        .unwrap()
        .get(0);
    let audit_status:String=auditor.query_one("SELECT settlement.audit_reconciliation('00000000-0000-0000-0000-000000000003',$1)->>'result'",&[&order]).unwrap().get(0);
    let retry = fin.query_one(reconcile, &[&FIN, &order]);
    println!(
        "statement first: {status}, {audit_status}, retry denied={}",
        retry.is_err()
    );
    assert_eq!(status, "REVIEW_REQUIRED");
    assert_eq!(audit_status, "ORIGINAL_MATCH_REVIEW_REQUIRED");
    assert_eq!(retry.unwrap_err().code().unwrap().code(), "42501");
    assert!(
        admin
            .query_one(
                "SELECT NOT EXISTS(SELECT 1 FROM settlement.exception_event WHERE order_id=$1)",
                &[&order]
            )
            .unwrap()
            .get::<_, bool>(0)
    );
    sim.query_one(
        observe,
        &[&"prov-3", &3i64, &"REORG", &"USDT_TRON", &"1000000000000"],
    )
    .unwrap();
    assert!(fin.query_one(reconcile, &[&FIN, &order]).is_err());
    let hold = "SELECT settlement.hold_single_leg('00000000-0000-0000-0000-000000000008',$1)";
    for fresh in [true, false] {
        assert_eq!(
            reviewer
                .query_one(hold, &[&order])
                .unwrap()
                .get::<_, bool>(0),
            fresh
        );
    }
    assert!(
        reviewer
            .query_one(
                "SELECT settlement.review_compensation('00000000-0000-0000-0000-000000000008',$1)",
                &[&order]
            )
            .is_err()
    );
    println!("PASS one-sided loss held for review, unilateral compensation denied");
    statement.query_one(bank_line, &[&"REVERSED"]).unwrap();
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

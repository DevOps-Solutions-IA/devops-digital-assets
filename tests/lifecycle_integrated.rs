#[path = "common/rfq.rs"]
mod rfq;
use digital_assets_lab::adapters::lifecycle_store::{
    Cancellation, Error, LifecycleStore, Role, Status,
};
use digital_assets_lab::adapters::quote_store::QuoteStore;
use postgres::{Client, Config, NoTls};
use serde_json::Value;
use std::{
    path::{Path, PathBuf},
    sync::{Arc, Barrier},
    thread,
    time::{Duration, SystemTime, UNIX_EPOCH},
};
const FIN: &str = "00000000-0000-0000-0000-000000000001";
const REV: &str = "00000000-0000-0000-0000-000000000008";
const REV_AFTER: &str = "00000000-0000-0000-0000-000000000018";
const OP: &str = "00000000-0000-0000-0000-000000000011";
const AP: &str = "00000000-0000-0000-0000-000000000012";
const OTHER: &str = "00000000-0000-0000-0000-000000000013";
const PORT: u16 = 55490;
fn conn(p: &Path, role: &str) -> Client {
    let mut c = Config::new();
    c.host_path(p)
        .port(PORT)
        .user(role)
        .dbname("postgres")
        .options("-c statement_timeout=5000 -c lock_timeout=3000");
    c.connect(NoTls).unwrap()
}
fn make_order(p: &Path, name: &str) -> i64 {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let mut q = QuoteStore::connect_local(p, PORT).unwrap();
    let mut o = conn(p, "lab_client_op");
    let mut a = conn(p, "lab_client_approver");
    let h = q
        .publish(
            name,
            "order-case",
            "lab-wallet",
            &rfq::selected_route(now, name),
        )
        .unwrap();
    o.query_one(
        "SELECT orders.accept_quote($1::text::uuid,$2,$3)",
        &[&OP, &name, &h],
    )
    .unwrap();
    a.query_one(
        "SELECT orders.approve_quote($1::text::uuid,$2,$3,$2)",
        &[&AP, &name, &h],
    )
    .unwrap()
    .get(0)
}
#[test]
#[ignore = "requires complete local migration chain and settlement fixture"]
fn integrated_lifecycle() {
    let p = PathBuf::from(std::env::var("DDA_LAB_SOCKET").unwrap());
    let mut admin = conn(&p, &std::env::var("DDA_LAB_ADMIN").unwrap());
    let original = admin
        .query_one(
            "SELECT order_id,journal_id FROM settlement.reconciliation WHERE tenant_id='a'",
            &[],
        )
        .unwrap();
    let oid: i64 = original.get(0);
    let jid: i64 = original.get(1);
    let mut a = LifecycleStore::connect_local(&p, PORT, Role::ClientApprover).unwrap();
    let mut f = LifecycleStore::connect_local(&p, PORT, Role::Finance).unwrap();
    let mut r = LifecycleStore::connect_local(&p, PORT, Role::Reviewer).unwrap();
    let mut other = LifecycleStore::connect_local(&p, PORT, Role::OtherClientApprover).unwrap();
    assert_eq!(a.status(AP, oid).unwrap().status, Status::ReviewRequired);
    assert_eq!(other.status(OTHER, oid), Err(Error::Denied));
    assert_eq!(
        a.cancel(AP, oid, Cancellation::ClientRequest),
        Err(Error::Denied)
    );
    assert_eq!(f.compensate(FIN, oid), Err(Error::Denied));
    let reversed:Value=admin.query_one("SELECT jsonb_agg(jsonb_build_object('account',account_id,'asset',asset,'side',CASE side WHEN 'D' THEN 'C' ELSE 'D' END,'units',units::text) ORDER BY line_no) FROM ledger.posting WHERE tenant_id='a' AND journal_id=$1",&[&jid]).unwrap().get(0);
    let mut finance = conn(&p, "lab_fin_a");
    let denial = finance
        .query_one(
            "SELECT ledger.post_scoped($1::text::uuid,'manual-reversal',$2,$3)",
            &[&FIN, &reversed, &jid],
        )
        .unwrap_err();
    assert_eq!(denial.code().unwrap().code(), "42501");
    let denial = finance
        .query_one(
            "SELECT ledger.post_scoped($1::text::uuid,'lab-compensate-reserved',$2,NULL)",
            &[&FIN, &reversed],
        )
        .unwrap_err();
    assert_eq!(denial.code().unwrap().code(), "42501");
    assert_eq!(f.review(FIN, oid), Err(Error::Denied));
    assert!(r.review(REV, oid).unwrap());
    assert!(!r.review(REV, oid).unwrap());
    // The reviewer can lose authority while finance waits for the final journal lock.
    let mut holder = conn(&p, &std::env::var("DDA_LAB_ADMIN").unwrap());
    let mut lock = holder.transaction().unwrap();
    lock.query_one("SELECT pg_advisory_xact_lock(hashtextextended('a'||chr(31)||'lab-compensate-'||$1::bigint::text,0))", &[&oid]).unwrap();
    let path = p.clone();
    let waiting = thread::spawn(move || {
        let mut db = conn(&path, "lab_fin_a");
        db.batch_execute("SET application_name='compensation-review-race'")
            .unwrap();
        db.query_one(
            "SELECT settlement.apply_compensation($1::text::uuid,$2)",
            &[&FIN, &oid],
        )
    });
    let mut observed = false;
    for _ in 0..60 {
        if admin.query_one("SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='compensation-review-race' AND wait_event='advisory')", &[]).unwrap().get::<_,bool>(0) {
            observed = true;
            break;
        }
        thread::sleep(Duration::from_millis(20));
    }
    assert!(observed, "final ledger wait not observed");
    admin
        .execute(
            "UPDATE identity.membership SET active=false WHERE tenant_id='a' AND subject='ra'",
            &[],
        )
        .unwrap();
    lock.commit().unwrap();
    let result = waiting.join().unwrap();
    let rows: i64 = admin
        .query_one(
            "SELECT count(*) FROM settlement.compensation WHERE order_id=$1",
            &[&oid],
        )
        .unwrap()
        .get(0);
    println!("review revocation during ledger wait: compensation rows={rows}");
    assert_eq!(rows, 0);
    assert_eq!(result.unwrap_err().code().unwrap().code(), "42501");
    admin
        .execute(
            "UPDATE identity.membership SET active=true WHERE tenant_id='a' AND subject='ra'",
            &[],
        )
        .unwrap();
    assert_eq!(r.review(REV, oid), Err(Error::Denied));
    admin.execute("INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at) VALUES ($1::text::uuid,'a','ra',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour',clock_timestamp()-interval '1 second')", &[&REV_AFTER]).unwrap();
    println!("PASS reviewer authority refreshed, revoked session not resurrected");
    // Two simultaneous calls must return the same compensating journal.
    let b = Arc::new(Barrier::new(2));
    let results: Vec<_> = (0..2)
        .map(|_| {
            let p = p.clone();
            let b = b.clone();
            thread::spawn(move || {
                let mut s = LifecycleStore::connect_local(&p, PORT, Role::Finance).unwrap();
                b.wait();
                s.compensate(FIN, oid).unwrap()
            })
        })
        .collect();
    let ids: Vec<i64> = results.into_iter().map(|h| h.join().unwrap()).collect();
    assert_eq!(ids[0], ids[1]);
    assert_eq!(a.status(AP, oid).unwrap().status, Status::CompensatedLab);
    assert!(admin.query_one("SELECT count(*)=1 FROM settlement.compensation c JOIN ledger.journal j ON j.tenant_id=c.tenant_id AND j.journal_id=c.journal_id WHERE c.order_id=$1 AND j.reverses_id=$2",&[&oid,&jid]).unwrap().get::<_,bool>(0));
    assert!(admin.query_one("SELECT NOT EXISTS(SELECT 1 FROM ledger.posting WHERE tenant_id='a' AND journal_id IN($1,$2) GROUP BY asset,account_id HAVING sum(CASE side WHEN 'D' THEN units ELSE -units END)<>0)",&[&jid,&ids[0]]).unwrap().get::<_,bool>(0));
    println!(
        "PASS 01: distinct review, direct generic reversal denied, concurrent idempotent compensation, exact balances"
    );
    let barrier = Arc::new(Barrier::new(2));
    let workers: Vec<_> = (0..2)
        .map(|_| {
            let path = p.clone();
            let wait = barrier.clone();
            thread::spawn(move || {
                let mut db = conn(&path, "lab_fin_a");
                wait.wait();
                db.query_one(
                    "SELECT ledger.consume_verified($1::text::uuid,100)",
                    &[&FIN],
                )
                .unwrap()
                .get::<_, i32>(0)
            })
        })
        .collect();
    let processed: i32 = workers.into_iter().map(|x| x.join().unwrap()).sum();
    assert_eq!(processed, 5);
    assert_eq!(
        finance
            .query_one(
                "SELECT ledger.consume_verified($1::text::uuid,100)",
                &[&FIN]
            )
            .unwrap()
            .get::<_, i32>(0),
        0
    );
    println!("PASS concurrent ledger projection with historical receipt and zero duplicate");
    let cancelled = make_order(&p, "lifecycle-cancel");
    assert_eq!(
        a.status(AP, cancelled).unwrap().status,
        Status::AwaitingWalletAndFunding
    );
    assert_eq!(
        a.cancel(AP, cancelled, Cancellation::QuoteExpired),
        Err(Error::Denied)
    );
    assert_eq!(
        other.cancel(OTHER, cancelled, Cancellation::ClientRequest),
        Err(Error::Denied)
    );
    assert!(
        a.cancel(AP, cancelled, Cancellation::ClientRequest)
            .unwrap()
    );
    assert!(
        !a.cancel(AP, cancelled, Cancellation::ClientRequest)
            .unwrap()
    );
    assert_eq!(a.status(AP, cancelled).unwrap().status, Status::Cancelled);
    let mut bank = conn(&p, "lab_bank_observer");
    assert_eq!(
        bank.query_one(
            "SELECT settlement.bind_funding($1,'cancelled-reference')",
            &[&cancelled]
        )
        .unwrap_err()
        .code()
        .unwrap()
        .code(),
        "42501"
    );
    assert_eq!(r.review(REV_AFTER, cancelled), Err(Error::Denied));
    let pending = make_order(&p, "lifecycle-pending");
    bank.query_one(
        "SELECT settlement.bind_funding($1,'pending-reference')",
        &[&pending],
    )
    .unwrap();
    assert_eq!(
        a.cancel(AP, pending, Cancellation::ClientRequest),
        Err(Error::Denied)
    );
    println!(
        "PASS 02: cancellation, wrong tenant, premature expiry, pending funding and new funding denied"
    );
    // Consume the actual order outbox under two concurrent transactions.
    let b = Arc::new(Barrier::new(2));
    let workers: Vec<_> = (0..2)
        .map(|_| {
            let p = p.clone();
            let b = b.clone();
            thread::spawn(move || {
                let mut s = LifecycleStore::connect_local(&p, PORT, Role::Finance).unwrap();
                b.wait();
                s.consume(FIN, 100).unwrap()
            })
        })
        .collect();
    let count: i32 = workers.into_iter().map(|w| w.join().unwrap()).sum();
    assert_eq!(count, 3);
    assert_eq!(f.consume(FIN, 100), Ok(0));
    assert_eq!(f.consume(FIN, 0), Err(Error::Invalid));
    assert!(admin.query_one("SELECT count(*)=3 FROM orders.local_projection p JOIN orders.order_outbox e USING(tenant_id,order_id,event_id)",&[]).unwrap().get::<_,bool>(0));
    check_return(&p, pending);
    assert_eq!(a.status(AP, pending).unwrap().status, Status::ReturnedLab);
    assert_eq!(a.status(AP, pending).unwrap().total_units, "102100000");
    println!(
        "PASS 03: concurrent outbox consume, exactly three scoped projections, zero duplicate, typed customer status"
    );
}

fn check_return(path: &Path, order: i64) {
    use aws_lc_rs::hmac;
    use digital_assets_lab::{
        adapters::settlement_store::BankStore,
        domain::{
            fiat::{BankState, Observation},
            money::{Amount, Asset},
        },
    };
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
    let mut bank = BankStore::connect_local(path, PORT, &[7; 32]).unwrap();
    let mut feed = conn(path, "lab_bank_statement");
    let mut reviewer = conn(path, "lab_review_a");
    let mut finance = conn(path, "lab_fin_a");
    let transition = "SELECT settlement.return_lab($1::text::uuid,$2,$3)";
    let line = "SELECT settlement.attest_line('pending-reference','USD','100000000','FIAT',$1)";
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    for (sequence, status) in [
        (1, BankState::Pending),
        (2, BankState::Confirmed),
        (3, BankState::Reversed),
    ] {
        let o = Observation {
            tenant: "a".into(),
            reference: "pending-reference".into(),
            event_id: format!("return-{sequence}"),
            sequence,
            principal: Amount::new(Asset::Usd, 100000000),
            observed_at: now,
            status,
        };
        bank.record(&o, &tag(&o)).unwrap();
        if sequence == 2 {
            feed.query_one(line, &[&"CONFIRMED"]).unwrap();
            assert!(
                finance
                    .query_one(transition, &[&FIN, &order, &"AUTHORIZED"])
                    .is_err()
            );
            reviewer
                .query_one(transition, &[&REV_AFTER, &order, &"REVIEW"])
                .unwrap();
            finance
                .query_one(transition, &[&FIN, &order, &"AUTHORIZED"])
                .unwrap();
            assert!(
                finance
                    .query_one(transition, &[&FIN, &order, &"RETURNED_LAB"])
                    .is_err()
            );
        }
    }
    assert!(
        finance
            .query_one(transition, &[&FIN, &order, &"RETURNED_LAB"])
            .is_err()
    );
    feed.query_one(line, &[&"REVERSED"]).unwrap();
    for fresh in [true, false] {
        assert_eq!(
            finance
                .query_one(transition, &[&FIN, &order, &"RETURNED_LAB"])
                .unwrap()
                .get::<_, bool>(0),
            fresh
        );
    }
    println!(
        "PASS dual authorized laboratory return requires matching reversal statement and rejects premature closure"
    );
}

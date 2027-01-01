//! F02 loopback broker. Input/output only through private BFF pipes; no secrets in logs.
use digital_assets_lab::adapters::{
    login_attempt::{LoginAttempt, LoginError, SessionBroker},
    oidc::PinnedIssuer,
};
use postgres::{Client, Config, NoTls};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    env, fs,
    io::{self, BufRead, Write},
    path::PathBuf,
    time::Duration,
};

use digital_assets_lab::domain::money::{Amount, Asset};

fn amount_json(asset: Asset, raw: &Value) -> Result<Value> {
    let units = raw.as_str().ok_or("invalid amount")?;
    let amount = Amount::parse(asset, units).map_err(|_| "invalid exact amount")?;
    let network = match amount.asset() {
        Asset::Usd | Asset::Cop => "FIAT",
        Asset::UsdcEthereum | Asset::UsdtEthereum => "ETHEREUM",
        Asset::UsdtTron => "TRON",
    };
    Ok(
        json!({"asset":amount.asset().code(),"network":network,"scale":amount.asset().scale(),"minor_units":units}),
    )
}
fn portal_denial(result: &Value) -> Result<Value> {
    let status = result["status"].as_u64().ok_or("invalid portal status")?;
    if !matches!(status, 200 | 400 | 401 | 403 | 404) || !result["body"].is_object() {
        return Err("invalid portal result".into());
    }
    if status != 200 {
        let code = match status {
            400 => "INVALID_INPUT",
            401 => "UNAUTHENTICATED",
            403 => "FORBIDDEN",
            404 => "NOT_FOUND",
            _ => return Err("invalid status".into()),
        };
        return Ok(json!({"status":status,"body":{"code":code}}));
    }
    Ok(result.clone())
}
fn leak_free(v: &Value) -> bool {
    let dumped = v.to_string();
    ![
        "estimated_own_cost",
        "income_tax",
        "\"net\"",
        "\"route\"",
        "\"journal\"",
        "\"ica\"",
        "\"gmf\"",
        "source_name",
        "terms_hash",
        "wallet_ref",
    ]
    .iter()
    .any(|k| dumped.contains(k))
}
fn money_units(asset: Asset, units: &Value) -> Result<Value> {
    amount_json(asset, units)
}
fn document_item(row: &Value, full: bool) -> Result<Value> {
    let order_id = row["order_id"].as_str().ok_or("invalid order id")?;
    let parsed = order_id.parse::<i64>()?;
    if parsed <= 0 || parsed.to_string() != order_id {
        return Err("invalid order id".into());
    }
    let kind = row["kind"].as_str().ok_or("invalid kind")?;
    if !matches!(kind, "INVOICE_LAB" | "CREDIT_LAB") {
        return Err("invalid kind".into());
    }
    let digest = row["digest"].as_str().ok_or("invalid digest")?;
    if digest.len() != 64
        || !digest
            .bytes()
            .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
    {
        return Err("invalid digest".into());
    }
    if row["legal_invoice"] != false {
        return Err("legal invoice claimed".into());
    }
    let state = row["status"].as_str().ok_or("invalid order state")?;
    if !matches!(
        state,
        "RETURNED_LAB"
            | "REVIEW_REQUIRED"
            | "COMPENSATED_LAB"
            | "CANCELLED"
            | "RECONCILED_LAB"
            | "SIMULATION_PENDING"
            | "AWAITING_WALLET_AND_FUNDING"
    ) {
        return Err("invalid state".into());
    }
    let asset: Asset = serde_json::from_value(row["asset"].clone())?;
    let mut out = json!({
        "order_id":order_id,"kind":kind,"digest":digest,"legal_invoice":false,"status":state,
        "principal":money_units(asset,&row["principal_units"])?,
        "fee":money_units(asset,&row["fee_units"])?,
        "iva":money_units(asset,&row["iva_units"])?
    });
    if full {
        if row["mode"] != "LAB_ONLY"
            || row["real_funds"] != false
            || row["rounding"] != "HALF_UP_V1"
        {
            return Err("invalid document mode".into());
        }
        out["rounding"] = json!("HALF_UP_V1");
        out["mode"] = json!("LAB_ONLY");
        out["real_funds"] = json!(false);
        if kind == "CREDIT_LAB" {
            let rev = row["reverses_digest"]
                .as_str()
                .ok_or("missing reverse digest")?;
            if rev.len() != 64
                || !rev
                    .bytes()
                    .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
            {
                return Err("invalid reverse digest".into());
            }
            out["reverses_digest"] = json!(rev);
        } else if !row["reverses_digest"].is_null() {
            return Err("invoice reverse digest".into());
        }
    }
    if !leak_free(&out) {
        return Err("document leak".into());
    }
    Ok(out)
}
fn document_page_result(result: Value) -> Result<Value> {
    let denied = portal_denial(&result)?;
    if denied["status"] != 200 {
        return Ok(denied);
    }
    if result["body"]["mode"] != "LAB_ONLY" || result["body"]["real_funds"] != false {
        return Err("invalid document page".into());
    }
    let page = result["body"]["items"]
        .as_array()
        .ok_or("invalid document items")?;
    if page.len() > 20 {
        return Err("invalid page length".into());
    }
    let mut rows = Vec::with_capacity(page.len());
    let mut previous: Option<(i64, String)> = None;
    for row in page {
        let item = document_item(row, false)?;
        let key = (
            item["order_id"]
                .as_str()
                .ok_or("invalid order id")?
                .parse::<i64>()?,
            item["kind"].as_str().ok_or("invalid kind")?.to_string(),
        );
        if previous.as_ref().is_some_and(|p| key >= *p) {
            return Err("invalid document ordering".into());
        }
        previous = Some(key);
        rows.push(item);
    }
    let next = &result["body"]["next_before"];
    if !next.is_null() {
        let cursor = next.as_str().ok_or("invalid next cursor")?;
        let last = rows.last().ok_or("empty next cursor")?;
        let expect = format!(
            "{}:{}",
            last["order_id"].as_str().ok_or("invalid order id")?,
            last["kind"].as_str().ok_or("invalid kind")?
        );
        if cursor != expect {
            return Err("invalid next cursor".into());
        }
    }
    Ok(
        json!({"status":200,"body":{"items":rows,"next_before":next,"mode":"LAB_ONLY","real_funds":false}}),
    )
}
fn document_get_result(result: Value) -> Result<Value> {
    let denied = portal_denial(&result)?;
    if denied["status"] != 200 {
        return Ok(denied);
    }
    Ok(json!({"status":200,"body":document_item(&result["body"], true)?}))
}
fn history_result(result: Value) -> Result<Value> {
    let denied = portal_denial(&result)?;
    if denied["status"] != 200 {
        return Ok(denied);
    }
    let body = &result["body"];
    if body["mode"] != "LAB_ONLY" || body["real_funds"] != false {
        return Err("invalid history".into());
    }
    let order_id = body["order_id"].as_str().ok_or("invalid order id")?;
    let parsed = order_id.parse::<i64>()?;
    if parsed <= 0 || parsed.to_string() != order_id {
        return Err("invalid order id".into());
    }
    let state = body["status"].as_str().ok_or("invalid order state")?;
    if !matches!(
        state,
        "RETURNED_LAB"
            | "REVIEW_REQUIRED"
            | "COMPENSATED_LAB"
            | "CANCELLED"
            | "RECONCILED_LAB"
            | "SIMULATION_PENDING"
            | "AWAITING_WALLET_AND_FUNDING"
    ) {
        return Err("invalid state".into());
    }
    let uncertainty = body["uncertainty"].as_bool().ok_or("invalid uncertainty")?;
    let compensated = body["compensated"]
        .as_bool()
        .ok_or("invalid compensation")?;
    if uncertainty != (state == "REVIEW_REQUIRED") {
        return Err("uncertainty mismatch".into());
    }
    let statements = body["statements"].as_array().ok_or("invalid statements")?;
    if statements.len() > 8 {
        return Err("unbounded statements".into());
    }
    let mut lines = Vec::new();
    for line in statements {
        let kind = line["kind"].as_str().ok_or("invalid statement kind")?;
        let status = line["status"].as_str().ok_or("invalid statement status")?;
        if !matches!(
            (kind, status),
            ("BANK", "CONFIRMED" | "REVERSED") | ("PROVIDER", "FINAL" | "REORG")
        ) {
            return Err("invalid statement".into());
        }
        let asset: Asset = serde_json::from_value(line["asset"].clone())?;
        let original_asset: Asset = serde_json::from_value(line["original_asset"].clone())?;
        let corrected = line["corrected"].as_bool().ok_or("invalid correction")?;
        let current = (
            line["asset"].as_str().ok_or("invalid statement asset")?,
            line["units"].as_str().ok_or("invalid statement units")?,
        );
        let original = (
            line["original_asset"]
                .as_str()
                .ok_or("invalid original asset")?,
            line["original_units"]
                .as_str()
                .ok_or("invalid original units")?,
        );
        if corrected != (current != original) {
            return Err("correction mismatch".into());
        }
        lines.push(json!({
            "kind":kind,
            "status":status,
            "amount":money_units(asset,&line["units"])?,
            "original_amount":money_units(original_asset,&line["original_units"])?,
            "corrected":corrected
        }));
    }
    let documents = body["documents"].as_array().ok_or("invalid documents")?;
    if documents.len() > 2 {
        return Err("unbounded documents".into());
    }
    let mut docs = Vec::new();
    for doc in documents {
        let kind = doc["kind"].as_str().ok_or("invalid kind")?;
        let digest = doc["digest"].as_str().ok_or("invalid digest")?;
        if !matches!(kind, "INVOICE_LAB" | "CREDIT_LAB")
            || digest.len() != 64
            || !digest
                .bytes()
                .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
        {
            return Err("invalid history document".into());
        }
        docs.push(json!({"kind":kind,"digest":digest}));
    }
    let out = json!({"status":200,"body":{"order_id":order_id,"status":state,"uncertainty":uncertainty,"compensated":compensated,"statements":lines,"documents":docs,"mode":"LAB_ONLY","real_funds":false}});
    if !leak_free(&out) {
        return Err("history leak".into());
    }
    Ok(out)
}
fn portal_result(mut result: Value, list: bool) -> Result<Value> {
    let status = result["status"].as_u64().ok_or("invalid portal status")?;
    if !matches!(status, 200 | 400 | 401 | 403) || !result["body"].is_object() {
        return Err("invalid portal result".into());
    }
    if status != 200 {
        let code = match status {
            400 => "INVALID_INPUT",
            401 => "UNAUTHENTICATED",
            403 => "FORBIDDEN",
            _ => return Err("invalid status".into()),
        };
        return Ok(json!({"status":status,"body":{"code":code}}));
    }
    if !list {
        let count = result["body"]["approved_order_count"]
            .as_str()
            .ok_or("invalid count")?;
        let count_number = count.parse::<u64>()?;
        if count_number.to_string() != count
            || result["body"]["mode"] != "LAB_ONLY"
            || result["body"]["real_funds"] != false
        {
            return Err("invalid overview".into());
        }
        let detail = result["body"]["can_read_orders"]
            .as_bool()
            .ok_or("invalid detail scope")?;
        return Ok(
            json!({"status":200,"body":{"approved_order_count":count,"can_read_orders":detail,"mode":"LAB_ONLY","real_funds":false}}),
        );
    }
    let page = result["body"]["items"]
        .as_array_mut()
        .ok_or("invalid order items")?;
    if page.len() > 20 {
        return Err("invalid page length".into());
    }
    let mut rows = Vec::with_capacity(page.len());
    let mut previous: Option<i64> = None;
    for row in page {
        let order_id = row["order_id"].as_str().ok_or("invalid order id")?;
        let parsed = order_id.parse::<i64>()?;
        if parsed <= 0 || parsed.to_string() != order_id || previous.is_some_and(|p| parsed >= p) {
            return Err("invalid order ordering".into());
        }
        previous = Some(parsed);
        let quote_id = row["quote_id"].as_str().ok_or("invalid quote id")?;
        if !checked(quote_id, 1, 128) {
            return Err("invalid quote id".into());
        }
        let approved_at = row["approved_at"]
            .as_i64()
            .filter(|t| *t > 0)
            .ok_or("invalid approval time")?;
        let state = row["status"].as_str().ok_or("invalid order state")?;
        if !matches!(
            state,
            "RETURNED_LAB"
                | "REVIEW_REQUIRED"
                | "COMPENSATED_LAB"
                | "CANCELLED"
                | "RECONCILED_LAB"
                | "SIMULATION_PENDING"
                | "AWAITING_WALLET_AND_FUNDING"
        ) {
            return Err("invalid state".into());
        }
        let principal: Asset = serde_json::from_value(row["principal_asset"].clone())?;
        let delivery: Asset = serde_json::from_value(row["delivery_asset"].clone())?;
        rows.push(json!({"order_id":order_id,"quote_id":quote_id,"approved_at":approved_at,"status":state,
            "principal":amount_json(principal,&row["principal_units"])?,"fee":amount_json(principal,&row["fee_units"])?,
            "total":amount_json(principal,&row["total_units"])?,"delivery":amount_json(delivery,&row["delivery_units"])?}));
    }
    let next = &result["body"]["next_before"];
    if !next.is_null()
        && (next.as_str().is_none() || previous.map(|n| n.to_string()).as_deref() != next.as_str())
    {
        return Err("invalid next cursor".into());
    }
    Ok(json!({"status":200,"body":{"items":rows,"next_before":next}}))
}

const ISSUER: &str = "http://127.0.0.1:55486";
const CLIENT_ID: &str = "dda-local-client";
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    action: String,
    #[serde(default)]
    tenant: String,
    #[serde(default)]
    handle: String,
    #[serde(default)]
    before: Option<String>,
    #[serde(default)]
    limit: Option<i32>,
    #[serde(default)]
    order: String,
    #[serde(default)]
    kind: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Finish {
    state: String,
    token: String,
    handle: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Pin {
    kid: String,
    n: String,
    e: String,
}
fn checked(s: &str, min: usize, max: usize) -> bool {
    (min..=max).contains(&s.len())
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}
fn read<T: serde::de::DeserializeOwned>(input: &mut impl BufRead) -> Result<T> {
    let mut line = Vec::new();
    let n = io::Read::take(input, 16385).read_until(b'\n', &mut line)?;
    if n == 0 || n > 16384 || !line.ends_with(b"\n") {
        return Err("invalid input".into());
    }
    Ok(serde_json::from_slice(&line)?)
}
fn emit(v: &Value) -> Result<()> {
    let mut out = io::stdout().lock();
    serde_json::to_writer(&mut out, v)?;
    out.write_all(b"\n")?;
    out.flush()?;
    Ok(())
}
fn connection(socket: &PathBuf, port: u16, user: &str) -> Result<Client> {
    if !socket.is_absolute() || !socket.is_dir() || port == 0 {
        return Err("invalid socket".into());
    }
    Ok(Config::new()
        .host_path(socket)
        .port(port)
        .user(user)
        .dbname("postgres")
        .connect_timeout(Duration::from_secs(3))
        .options("-c statement_timeout=5000")
        .connect(NoTls)?)
}
fn run() -> Result<()> {
    let socket = PathBuf::from(env::var("DDA_WEB_SOCKET")?);
    let port: u16 = env::var("DDA_WEB_PGPORT")?.parse()?;
    let mut input = io::stdin().lock();
    let q: Request = read(&mut input)?;
    match q.action.as_str() {
        "begin"
            if checked(&q.tenant, 1, 128)
                && q.handle.is_empty()
                && q.before.is_none()
                && q.limit.is_none() =>
        {
            let pin: Pin = serde_json::from_slice(&fs::read(env::var("DDA_PIN")?)?)?;
            let issuer = PinnedIssuer::new(ISSUER, CLIENT_ID, &pin.kid, &pin.n, &pin.e)
                .map_err(|_| "issuer pin")?;
            let a = LoginAttempt::new().map_err(|_| "entropy")?;
            let mut broker = SessionBroker::connect_local(&socket, "lab_oidc_broker", port)
                .map_err(|_| "broker unavailable")?;
            if let Err(error) = broker.begin(&a, &q.tenant, ISSUER) {
                if matches!(error, LoginError::Denied | LoginError::Invalid) {
                    emit(&json!({"error":"DENIED"}))?;
                    return Ok(());
                }
                return Err("broker unavailable".into());
            }
            emit(
                &json!({"state":a.state(),"nonce":a.nonce(),"verifier":a.verifier(),"challenge":a.challenge().map_err(|_|"challenge")?}),
            )?;
            let f: Finish = read(&mut input)?;
            if !checked(&f.handle, 43, 43) || !checked(&f.state, 43, 43) || f.token.len() > 8192 {
                return Err("invalid callback".into());
            }
            let session = broker
                .finish(&a, &f.state, &f.token, &issuer)
                .map_err(|_| "callback denied")?;
            // Bind only a signed-token-derived session, never a tenant or role supplied by browser.
            let mut db = connection(&socket, port, "lab_oidc_broker")?;
            db.query_one(
                "SELECT identity.bind_web_session($1,$2::text::uuid)",
                &[&f.handle, &session],
            )?;
            emit(&json!({"bound":true}))?;
        }
        "context" | "logout"
            if checked(&q.handle, 43, 43)
                && q.tenant.is_empty()
                && q.before.is_none()
                && q.limit.is_none() =>
        {
            let mut db = connection(&socket, port, "lab_web_runtime")?;
            if q.action == "logout" {
                db.query_one("SELECT identity.web_logout($1)", &[&q.handle])?;
                emit(&json!({"logged_out":true}))?;
            } else {
                let row = db.query_one("SELECT identity.web_context($1)", &[&q.handle])?;
                let context: Option<Value> = row.try_get(0)?;
                emit(&json!({"context":context}))?;
            }
        }
        "portal_overview"
            if checked(&q.handle, 43, 43)
                && q.tenant.is_empty()
                && q.before.is_none()
                && q.limit.is_none()
                && q.order.is_empty()
                && q.kind.is_empty() =>
        {
            let mut db = connection(&socket, port, "lab_web_runtime")?;
            let row = db.query_one("SELECT portal.overview($1)", &[&q.handle])?;
            let result: Value = row.try_get(0)?;
            emit(&portal_result(result, false)?)?;
        }
        "portal_documents"
            if checked(&q.handle, 43, 43)
                && q.tenant.is_empty()
                && q.order.is_empty()
                && q.kind.is_empty() =>
        {
            let before = q.before.as_deref().unwrap_or("");
            let limit = q.limit.ok_or("missing limit")?;
            if !(1..=20).contains(&limit) {
                return Err("invalid page".into());
            }
            if !before.is_empty() {
                let (oid, kind) = before.split_once(':').ok_or("invalid cursor")?;
                if oid
                    .parse::<i64>()
                    .ok()
                    .filter(|n| *n > 0 && n.to_string() == oid)
                    .is_none()
                    || !matches!(kind, "INVOICE_LAB" | "CREDIT_LAB")
                {
                    return Err("invalid cursor".into());
                }
            }
            let mut db = connection(&socket, port, "lab_web_runtime")?;
            let row = db.query_one(
                "SELECT portal.document_page($1,$2,$3)",
                &[&q.handle, &before, &limit],
            )?;
            let result: Value = row.try_get(0)?;
            emit(&document_page_result(result)?)?;
        }
        "portal_document"
            if checked(&q.handle, 43, 43)
                && q.tenant.is_empty()
                && q.before.is_none()
                && q.limit.is_none()
                && matches!(q.kind.as_str(), "INVOICE_LAB" | "CREDIT_LAB") =>
        {
            let order = q.order.parse::<i64>()?;
            if order <= 0 || order.to_string() != q.order {
                return Err("invalid order".into());
            }
            let mut db = connection(&socket, port, "lab_web_runtime")?;
            let row = db.query_one(
                "SELECT portal.document_get($1,$2,$3)",
                &[&q.handle, &order, &q.kind],
            )?;
            let result: Value = row.try_get(0)?;
            emit(&document_get_result(result)?)?;
        }
        "portal_order_history"
            if checked(&q.handle, 43, 43)
                && q.tenant.is_empty()
                && q.before.is_none()
                && q.limit.is_none()
                && q.kind.is_empty() =>
        {
            let order = q.order.parse::<i64>()?;
            if order <= 0 || order.to_string() != q.order {
                return Err("invalid order".into());
            }
            let mut db = connection(&socket, port, "lab_web_runtime")?;
            let row = db.query_one("SELECT portal.order_history($1,$2)", &[&q.handle, &order])?;
            let result: Value = row.try_get(0)?;
            emit(&history_result(result)?)?;
        }
        "portal_orders" if checked(&q.handle, 43, 43) && q.tenant.is_empty() => {
            let raw = q.before.as_deref().ok_or("missing cursor")?;
            let before = raw.parse::<i64>()?;
            let limit = q.limit.ok_or("missing limit")?;
            if before < 0 || before.to_string() != raw || !(1..=20).contains(&limit) {
                return Err("invalid page".into());
            }
            let mut db = connection(&socket, port, "lab_web_runtime")?;
            let row = db.query_one(
                "SELECT portal.order_page($1,$2,$3)",
                &[&q.handle, &before, &limit],
            )?;
            let result: Value = row.try_get(0)?;
            emit(&portal_result(result, true)?)?;
        }
        _ => return Err("invalid operation".into()),
    }
    Ok(())
}
fn main() {
    if run().is_err() {
        // Deliberately do not emit errors containing tokens or tenant data.
        let _ = emit(&json!({"error":"UNAVAILABLE"}));
        std::process::exit(1);
    }
}

#[cfg(test)]
mod portal_tests {
    use super::*;

    fn item() -> Value {
        json!({"order_id":"4","quote_id":"portal-test","approved_at":1797650000,
            "status":"REVIEW_REQUIRED","principal_asset":"USD","principal_units":"900719925474099300",
            "delivery_asset":"USDT_TRON","delivery_units":"1234567890123456789",
            "fee_units":"0","total_units":"900719925474099300","private_cost":"not-public","terms_hash":"not-public"})
    }
    #[test]
    fn portal_exact_strings_and_allowlist() {
        let result = portal_result(
            json!({"status":200,"body":{"items":[item()],"next_before":"4"}}),
            true,
        )
        .expect("valid synthetic projection");
        let o = &result["body"]["items"][0];
        assert_eq!(
            o["principal"],
            json!({"asset":"USD","network":"FIAT","scale":2,"minor_units":"900719925474099300"})
        );
        assert_eq!(
            o["delivery"],
            json!({"asset":"USDT_TRON","network":"TRON","scale":6,"minor_units":"1234567890123456789"})
        );
        assert!(o.get("private_cost").is_none() && o.get("terms_hash").is_none());
    }
    #[test]
    fn portal_invalid_amount_cursor_order_and_status_fail_closed() {
        for (k, v) in [
            ("principal_units", json!("18446744073709551616")),
            ("total_units", json!(1)),
            ("status", json!("PAID")),
            ("delivery_asset", json!("UNKNOWN")),
        ] {
            let mut row = item();
            row[k] = v;
            assert!(
                portal_result(
                    json!({"status":200,"body":{"items":[row],"next_before":null}}),
                    true
                )
                .is_err()
            );
        }
        assert!(
            portal_result(
                json!({"status":200,"body":{"items":[item()],"next_before":"3"}}),
                true
            )
            .is_err()
        );
        assert!(
            portal_result(
                json!({"status":200,"body":{"items":[item(),item()],"next_before":null}}),
                true
            )
            .is_err()
        );
    }
    #[test]
    fn portal_errors_and_overview_are_minimal_and_lab_only() {
        let r =
            portal_result(json!({"status":403,"body":{"tenant":"private"}}), true).expect("denial");
        assert_eq!(r, json!({"status":403,"body":{"code":"FORBIDDEN"}}));
        let mut body = json!({"approved_order_count":"2","can_read_orders":false,"mode":"LAB_ONLY","real_funds":false,"tenant":"private"});
        assert_eq!(
            portal_result(json!({"status":200,"body":body}), false).expect("summary")["body"]
                .as_object()
                .expect("object")
                .len(),
            4
        );
        body["real_funds"] = json!(true);
        assert!(portal_result(json!({"status":200,"body":body}), false).is_err());
    }
}

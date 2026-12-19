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
                && q.limit.is_none() =>
        {
            let mut db = connection(&socket, port, "lab_web_runtime")?;
            let row = db.query_one("SELECT portal.overview($1)", &[&q.handle])?;
            let result: Value = row.try_get(0)?;
            emit(&portal_result(result, false)?)?;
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

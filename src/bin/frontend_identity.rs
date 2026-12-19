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
        "begin" if checked(&q.tenant, 1, 128) && q.handle.is_empty() => {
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
        "context" | "logout" if checked(&q.handle, 43, 43) && q.tenant.is_empty() => {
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

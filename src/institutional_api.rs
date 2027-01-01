//! Local-only institutional application worker. Transport supplies bounded JSON over stdin.
use crate::{
    adapters::{
        policy_store::verified_model,
        settlement_store::{BankStore, Error as BankError, verify_bank_observation},
    },
    domain::{
        fiat::{BankState, Observation},
        money::{Amount, Asset},
        quote::FeePolicy,
        routing::{
            AcceptanceCurve, LabProvider, Offer, RiskPolicy, RouteRequest, Selection,
            SyntheticSigner, TrustedSyntheticSources, select,
        },
    },
};
use aws_lc_rs::hmac;
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use postgres::{Client, Config, NoTls};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    env, fs,
    io::{self, Read},
    os::unix::fs::MetadataExt,
    path::{Path, PathBuf},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

#[derive(Clone, Copy, Debug)]
struct Fault(u16, &'static str);
type Result<T> = std::result::Result<T, Fault>;
const INVALID: Fault = Fault(400, "INVALID_INPUT");
const AUTH: Fault = Fault(401, "UNAUTHENTICATED");
const DENIED: Fault = Fault(403, "FORBIDDEN");
const POLICY: Fault = Fault(422, "POLICY_REJECTED");
const UNAVAILABLE: Fault = Fault(503, "UNAVAILABLE");
fn db(e: postgres::Error) -> Fault {
    match e.code().map(|c| c.code()) {
        Some("28000") => AUTH,
        Some("42501") => DENIED,
        Some("23505") => Fault(409, "CONFLICT"),
        Some("P4290") => Fault(429, "RATE_LIMIT"),
        Some("23514" | "23503" | "22023" | "22P02") => POLICY,
        _ => UNAVAILABLE,
    }
}
fn trace_connection(start: Instant, ok: bool) {
    if env::var("DDA_TELEMETRY").as_deref() == Ok("1") {
        eprintln!(
            "{}",
            json!({"stage":"db_connect","duration_ms":start.elapsed().as_millis().min(120000),"outcome":if ok {"ok"} else {"error"}})
        );
    }
}
fn now() -> Result<u64> {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|v| v.as_secs())
        .map_err(|_| UNAVAILABLE)
}
fn id(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 128
        && s.bytes()
            .all(|v| v.is_ascii_alphanumeric() || b"_-".contains(&v))
}
fn uuid(s: &str) -> bool {
    s.len() == 36
        && s.bytes().enumerate().all(|(i, b)| {
            if [8, 13, 18, 23].contains(&i) {
                b == b'-'
            } else {
                b.is_ascii_digit() || b"abcdef".contains(&b)
            }
        })
}
fn hash(s: &str) -> bool {
    s.len() == 64
        && s.bytes()
            .all(|v| v.is_ascii_digit() || b"abcdef".contains(&v))
}
fn token(s: &Option<String>) -> Result<&str> {
    s.as_deref().filter(|v| uuid(v)).ok_or(AUTH)
}
fn body<T: for<'de> Deserialize<'de>>(v: Value) -> Result<T> {
    serde_json::from_value(v).map_err(|_| INVALID)
}
// Laboratory secret admission. No fallback to the process environment or to default keys.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct WireSecrets {
    rfq: String,
    bank: String,
    event: String,
}
struct Secrets {
    rfq: [u8; 32],
    bank: [u8; 32],
    event: [u8; 32],
}
impl Secrets {
    fn load(socket: &Path) -> Result<Self> {
        let directory = socket.parent().ok_or(UNAVAILABLE)?;
        let parent = fs::symlink_metadata(directory).map_err(|_| UNAVAILABLE)?;
        if !parent.is_dir() || parent.mode() & 0o777 != 0o700 {
            return Err(UNAVAILABLE);
        }
        let path = directory.join("api-secrets.json");
        let before = fs::symlink_metadata(&path).map_err(|_| UNAVAILABLE)?;
        if !before.is_file()
            || before.mode() & 0o777 != 0o600
            || before.nlink() != 1
            || before.uid() != parent.uid()
            || before.len() > 512
        {
            return Err(UNAVAILABLE);
        }
        let file = fs::File::open(path).map_err(|_| UNAVAILABLE)?;
        let opened = file.metadata().map_err(|_| UNAVAILABLE)?;
        if opened.dev() != before.dev()
            || opened.ino() != before.ino()
            || !opened.is_file()
            || opened.mode() & 0o777 != 0o600
            || opened.nlink() != 1
            || opened.uid() != parent.uid()
        {
            return Err(UNAVAILABLE);
        }
        let mut raw = Vec::new();
        file.take(513)
            .read_to_end(&mut raw)
            .map_err(|_| UNAVAILABLE)?;
        if raw.len() > 512 {
            return Err(UNAVAILABLE);
        }
        let wire: WireSecrets = serde_json::from_slice(&raw).map_err(|_| UNAVAILABLE)?;
        let decode = |value: &str| -> Result<[u8; 32]> {
            URL_SAFE_NO_PAD
                .decode(value)
                .map_err(|_| UNAVAILABLE)?
                .try_into()
                .map_err(|_| UNAVAILABLE)
        };
        let secrets = Self {
            rfq: decode(&wire.rfq)?,
            bank: decode(&wire.bank)?,
            event: decode(&wire.event)?,
        };
        if secrets.rfq == secrets.bank
            || secrets.rfq == secrets.event
            || secrets.bank == secrets.event
            || [secrets.rfq, secrets.bank, secrets.event]
                .iter()
                .any(|key| key.iter().all(|byte| *byte == 0))
        {
            return Err(UNAVAILABLE);
        }
        Ok(secrets)
    }
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    operation: String,
    token: Option<String>,
    idempotency_key: Option<String>,
    resource: Option<String>,
    body: Value,
}
#[derive(Serialize)]
struct Response {
    status: u16,
    body: Value,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct WireMoney {
    asset: Asset,
    minor_units: String,
}
impl WireMoney {
    fn amount(&self) -> Result<Amount> {
        Amount::parse(self.asset, &self.minor_units).map_err(|_| INVALID)
    }
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct QuoteInput {
    principal: WireMoney,
    target_asset: Asset,
    case_ref: String,
    wallet_ref: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Terms {
    terms_hash: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Cancel {
    reason: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Cursor {
    after_id: String,
    limit: i32,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct BankInput {
    tenant: String,
    reference: String,
    event_id: String,
    sequence: u64,
    principal: WireMoney,
    observed_at: u64,
    status: String,
    signature: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Authority {
    login: String,
    role: String,
    source: Option<String>,
    tenant: String,
}
struct App {
    socket: PathBuf,
    port: u16,
    secrets: Secrets,
}
fn lab_target() -> Result<PathBuf> {
    // Bind laboratory sockets to this checkout's target/, independent of host path.
    let exe = env::current_exe()
        .and_then(|path| path.canonicalize())
        .map_err(|_| UNAVAILABLE)?;
    let target = exe
        .parent()
        .and_then(Path::parent)
        .ok_or(UNAVAILABLE)?
        .to_path_buf();
    if target.file_name().and_then(|n| n.to_str()) != Some("target") {
        return Err(UNAVAILABLE);
    }
    Ok(target)
}
fn lab_endpoint() -> Result<(PathBuf, u16)> {
    let socket = PathBuf::from(env::var("DDA_API_SOCKET").map_err(|_| UNAVAILABLE)?);
    let root = lab_target()?;
    let socket = socket.canonicalize().map_err(|_| UNAVAILABLE)?;
    if !socket.starts_with(&root) || socket.file_name().and_then(|n| n.to_str()) != Some("socket") {
        return Err(UNAVAILABLE);
    }
    let port = env::var("DDA_API_PGPORT")
        .map_err(|_| UNAVAILABLE)?
        .parse()
        .map_err(|_| UNAVAILABLE)?;
    if port == 0 {
        return Err(UNAVAILABLE);
    }
    Ok((socket, port))
}
fn connect_lab(socket: &Path, port: u16, login: &str) -> Result<Client> {
    if !id(login) || !login.starts_with("lab_") {
        return Err(UNAVAILABLE);
    }
    let mut c = Config::new();
    c.host_path(socket)
        .port(port)
        .user(login)
        .dbname("postgres")
        .connect_timeout(Duration::from_secs(3))
        .options("-c statement_timeout=5000 -c lock_timeout=3000");
    let start = Instant::now();
    // Connection failure is infrastructure unavailability, including SQLSTATE 28000
    // from a missing lab role or peer-map rejection. Query-time 28000 stays AUTH via db().
    let result = c.connect(NoTls).map_err(|_| UNAVAILABLE);
    trace_connection(start, result.is_ok());
    result
}
impl App {
    fn from_env() -> Result<Self> {
        let (socket, port) = lab_endpoint()?;
        let secrets = Secrets::load(&socket)?;
        Ok(Self {
            socket,
            port,
            secrets,
        })
    }
    fn connect(&self, login: &str) -> Result<Client> {
        connect_lab(&self.socket, self.port, login)
    }
    fn authority(&self, s: &str) -> Result<Authority> {
        let v: Value = self
            .connect("lab_api_resolver")?
            .query_one("SELECT institutional.authorize($1::text::uuid)", &[&s])
            .map_err(db)?
            .try_get(0)
            .map_err(db)?;
        serde_json::from_value(v).map_err(|_| UNAVAILABLE)
    }
    fn handle(&self, r: Request) -> Result<Response> {
        let ok = |status, body| Ok(Response { status, body });
        if r.operation == "health" {
            let ready: bool = self
                .connect("lab_api_resolver")?
                .query_one("SELECT observability.api_ready()", &[])
                .map_err(db)?
                .try_get(0)
                .map_err(db)?;
            if !ready {
                return Err(UNAVAILABLE);
            }
            return ok(
                200,
                json!({"status":"ready","mode":"LAB_ONLY","real_funds":false}),
            );
        }
        if r.operation == "bankWebhook" {
            let w: BankInput = body(r.body)?;
            let sig = URL_SAFE_NO_PAD.decode(w.signature).map_err(|_| AUTH)?;
            let status = match w.status.as_str() {
                "PENDING" => BankState::Pending,
                "CONFIRMED" => BankState::Confirmed,
                "FAILED" => BankState::Failed,
                "REVERSED" => BankState::Reversed,
                _ => return Err(INVALID),
            };
            let o = Observation {
                tenant: w.tenant,
                reference: w.reference,
                event_id: w.event_id,
                sequence: w.sequence,
                principal: w.principal.amount()?,
                observed_at: w.observed_at,
                status,
            };
            let bank_key = self.secrets.bank;
            verify_bank_observation(&bank_key, &o, &sig).map_err(|e| match e {
                BankError::Signature => AUTH,
                _ => INVALID,
            })?;
            let started = Instant::now();
            let bank = BankStore::connect_local(&self.socket, self.port, &bank_key);
            trace_connection(started, bank.is_ok());
            let recorded =
                bank.map_err(|_| UNAVAILABLE)?
                    .record(&o, &sig)
                    .map_err(|e| match e {
                        BankError::Invalid => POLICY,
                        BankError::Signature => AUTH,
                        BankError::Database => UNAVAILABLE,
                        BankError::Denied => DENIED,
                        BankError::Conflict => Fault(409, "CONFLICT"),
                        BankError::Constraint => POLICY,
                    })?;
            return ok(200, json!({"recorded":recorded,"mode":"LAB_ONLY"}));
        }
        let s = token(&r.token)?;
        let auth = self.authority(s)?;
        let role = auth.role.as_str();
        let allowed = match r.operation.as_str() {
            "requestQuote" | "acceptQuote" => role == "CLIENT_OPERATOR",
            "getQuote" => matches!(role, "CLIENT_OPERATOR" | "CLIENT_APPROVER"),
            "approveQuote" | "getOrder" | "cancelOrder" | "orderEvents" => {
                role == "CLIENT_APPROVER"
            }
            _ => return Err(Fault(404, "NOT_FOUND")),
        };
        if !allowed {
            return Err(DENIED);
        }
        let resource = || r.resource.as_deref().filter(|v| id(v)).ok_or(INVALID);
        let idem = || {
            r.idempotency_key
                .as_deref()
                .filter(|v| id(v))
                .ok_or(INVALID)
        };
        let order = || {
            let v = resource()?;
            let n = v.parse::<i64>().map_err(|_| INVALID)?;
            if n <= 0 || n.to_string() != v {
                return Err(INVALID);
            }
            Ok(n)
        };
        match r.operation.as_str() {
            "requestQuote" => {
                let i: QuoteInput = body(r.body)?;
                if !id(&i.case_ref) || !id(&i.wallet_ref) {
                    return Err(INVALID);
                }
                let principal = i.principal.amount()?;
                let src = auth.source.ok_or(DENIED)?;
                let mut source = self.connect(&src)?;
                let replay: Option<Value> = source
                    .query_one(
                        "SELECT institutional.replay_quote($1::text::uuid,$2,$3,$4,$5,$6,$7)",
                        &[
                            &s,
                            &idem()?,
                            &i.case_ref,
                            &i.wallet_ref,
                            &principal.asset().code(),
                            &principal.units().to_string(),
                            &i.target_asset.code(),
                        ],
                    )
                    .map_err(db)?
                    .try_get(0)
                    .map_err(db)?;
                if let Some(prior) = replay {
                    return ok(201, prior);
                }

                let doc: Value = source
                    .query_one("SELECT institutional.quote_model($1::text::uuid)", &[&s])
                    .map_err(db)?
                    .try_get(0)
                    .map_err(db)?;
                let (model, _) = verified_model(doc).map_err(|_| POLICY)?;
                let curve = model.curve().map_err(|_| POLICY)?;
                let sel = simulate(principal, i.target_asset, &curve, &self.secrets.rfq)?;
                let term = sel.client_terms();
                let data:Value=source.query_one("SELECT institutional.issue_quote($1::text::uuid,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)",&[&s,&idem()?,&i.case_ref,&i.wallet_ref,&principal.asset().code(),&principal.units().to_string(),&i.target_asset.code(),&term.delivery.units().to_string(),&term.remuneration.units().to_string(),&term.total.units().to_string(),&i32::from(term.bps),&i64::from(term.policy_version),&i64::try_from(term.expires_at).map_err(|_|INVALID)?,&sel.audit_document()]).map_err(db)?.try_get(0).map_err(db)?;
                ok(201, data)
            }
            "getQuote" => {
                let data: Value = self
                    .connect(&auth.login)?
                    .query_one(
                        "SELECT institutional.read_quote($1::text::uuid,$2,$3)",
                        &[&s, &resource()?, &role],
                    )
                    .map_err(db)?
                    .try_get(0)
                    .map_err(db)?;
                ok(200, data)
            }
            "acceptQuote" | "approveQuote" => {
                let t: Terms = body(r.body)?;
                if !hash(&t.terms_hash) {
                    return Err(INVALID);
                }
                let mut c = self.connect(&auth.login)?;
                if r.operation == "acceptQuote" {
                    let fresh: bool = c
                        .query_one(
                            "SELECT orders.accept_quote($1::text::uuid,$2,$3)",
                            &[&s, &resource()?, &t.terms_hash],
                        )
                        .map_err(db)?
                        .try_get(0)
                        .map_err(db)?;
                    ok(200, json!({"accepted":true,"new":fresh}))
                } else {
                    let oid: i64 = c
                        .query_one(
                            "SELECT orders.approve_quote($1::text::uuid,$2,$3,$4)",
                            &[&s, &resource()?, &t.terms_hash, &idem()?],
                        )
                        .map_err(db)?
                        .try_get(0)
                        .map_err(db)?;
                    ok(201, json!({"order_id":oid.to_string()}))
                }
            }
            "getOrder" => {
                let data: Value = self
                    .connect(&auth.login)?
                    .query_one(
                        "SELECT orders.client_status($1::text::uuid,$2)",
                        &[&s, &order()?],
                    )
                    .map_err(db)?
                    .try_get(0)
                    .map_err(db)?;
                ok(200, data)
            }
            "cancelOrder" => {
                let i: Cancel = body(r.body)?;
                if !matches!(i.reason.as_str(), "CLIENT_REQUEST" | "QUOTE_EXPIRED") {
                    return Err(INVALID);
                }
                let fresh: bool = self
                    .connect(&auth.login)?
                    .query_one(
                        "SELECT settlement.cancel_lab($1::text::uuid,$2,$3)",
                        &[&s, &order()?, &i.reason],
                    )
                    .map_err(db)?
                    .try_get(0)
                    .map_err(db)?;
                ok(200, json!({"cancelled":true,"new":fresh}))
            }
            "orderEvents" => {
                let i: Cursor = body(r.body)?;
                let after = i.after_id.parse::<i64>().map_err(|_| INVALID)?;
                if after < 0 || after.to_string() != i.after_id || !(1..=100).contains(&i.limit) {
                    return Err(INVALID);
                }
                let data: Value = self
                    .connect(&auth.login)?
                    .query_one(
                        "SELECT institutional.order_events($1::text::uuid,$2,$3)",
                        &[&s, &after, &i.limit],
                    )
                    .map_err(db)?
                    .try_get(0)
                    .map_err(db)?;
                let derived = hmac::sign(
                    &hmac::Key::new(hmac::HMAC_SHA256, &self.secrets.event),
                    auth.tenant.as_bytes(),
                );
                let tenant_key = hmac::Key::new(hmac::HMAC_SHA256, derived.as_ref());
                let signed: Vec<Value> = data
                    .as_array()
                    .ok_or(UNAVAILABLE)?
                    .iter()
                    .map(|event| {
                        let payload = event.to_string();
                        let tag = hmac::sign(&tenant_key, payload.as_bytes());
                        json!({"payload":payload,"signature":URL_SAFE_NO_PAD.encode(tag.as_ref())})
                    })
                    .collect();
                ok(200, json!({"events":signed,"mode":"LAB_ONLY"}))
            }
            _ => Err(Fault(404, "NOT_FOUND")),
        }
    }
}
// The portal worker is a distinct private entry point. Its envelope has no
// institutional token, tenant, role, pricing or provider fields.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PortalQuoteRequest {
    operation: String,
    handle: String,
    resource: Option<String>,
    idempotency_key: Option<String>,
    body: Value,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PortalCursor {
    before: String,
    limit: i32,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PortalQuoteView {
    quote_id: String,
    principal: WireMoney,
    delivery: WireMoney,
    fee: WireMoney,
    total: WireMoney,
    terms_hash: String,
    expires_at: u64,
    wallet_ref: String,
    fee_bps: u16,
}
fn portal_money(w: WireMoney) -> Result<Value> {
    let a = w.amount().map_err(|_| UNAVAILABLE)?;
    let network = match a.asset() {
        Asset::Usd | Asset::Cop => "FIAT",
        Asset::UsdcEthereum | Asset::UsdtEthereum => "ETHEREUM",
        Asset::UsdtTron => "TRON",
    };
    Ok(
        json!({"asset":a.asset().code(),"minor_units":a.units().to_string(),"network":network,"scale":a.asset().scale()}),
    )
}
fn portal_quote_view(v: Value) -> Result<Value> {
    let q: PortalQuoteView = serde_json::from_value(v).map_err(|_| UNAVAILABLE)?;
    if !id(&q.quote_id)
        || !id(&q.wallet_ref)
        || !hash(&q.terms_hash)
        || q.expires_at == 0
        || q.expires_at > 8640000000000
        || q.fee_bps > 10000
        || q.principal.asset != q.fee.asset
        || q.principal.asset != q.total.asset
    {
        return Err(UNAVAILABLE);
    }
    Ok(
        json!({"quote_id":q.quote_id,"principal":portal_money(q.principal)?,
        "delivery":portal_money(q.delivery)?,"fee":portal_money(q.fee)?,"total":portal_money(q.total)?,
        "terms_hash":q.terms_hash,"expires_at":q.expires_at,"wallet_ref":q.wallet_ref,"fee_bps":q.fee_bps}),
    )
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct QuoteListItem {
    quote_id: String,
    status: String,
    expires_at: u64,
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct QuotePage {
    items: Vec<QuoteListItem>,
    next_before: Option<String>,
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct CaseRef {
    case_ref: String,
    asset: Asset,
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct WalletRef {
    wallet_ref: String,
    asset: Asset,
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct QuoteOptions {
    cases: Vec<CaseRef>,
    wallets: Vec<WalletRef>,
}
fn portal_page(v: Value) -> Result<Value> {
    let p: QuotePage = serde_json::from_value(v).map_err(|_| UNAVAILABLE)?;
    if p.items.len() > 20
        || p.items.iter().any(|x| {
            !id(&x.quote_id)
                || x.expires_at == 0
                || x.expires_at > 8640000000000
                || !matches!(
                    x.status.as_str(),
                    "OFFERED" | "ACCEPTED" | "APPROVED" | "EXPIRED"
                )
        })
        || p.items.windows(2).any(|w| w[0].quote_id <= w[1].quote_id)
        || p.next_before
            .as_ref()
            .is_some_and(|n| p.items.last().map(|x| &x.quote_id) != Some(n))
    {
        return Err(UNAVAILABLE);
    }
    serde_json::to_value(p).map_err(|_| UNAVAILABLE)
}
fn portal_options(v: Value) -> Result<Value> {
    let p: QuoteOptions = serde_json::from_value(v).map_err(|_| UNAVAILABLE)?;
    if p.cases.len() > 50
        || p.wallets.len() > 50
        || p.cases
            .iter()
            .any(|x| !id(&x.case_ref) || !matches!(x.asset, Asset::Usd | Asset::Cop))
        || p.wallets.iter().any(|x| {
            !id(&x.wallet_ref)
                || !matches!(
                    x.asset,
                    Asset::UsdcEthereum | Asset::UsdtEthereum | Asset::UsdtTron
                )
        })
    {
        return Err(UNAVAILABLE);
    }
    serde_json::to_value(p).map_err(|_| UNAVAILABLE)
}
impl App {
    fn handle_portal_quote(&self, r: PortalQuoteRequest) -> Result<Response> {
        let op = r.operation.as_str();
        // Strict shapes even for a private pipe; not a general-purpose proxy.
        let empty = r.body.as_object().is_some_and(|m| m.is_empty());
        let has_res = r.resource.as_deref().is_some_and(id);
        let has_key = r.idempotency_key.as_deref().is_some_and(id);
        let valid = match op {
            "requestQuote" => r.resource.is_none() && has_key,
            "getQuote" => has_res && r.idempotency_key.is_none() && empty,
            "acceptQuote" => has_res && r.idempotency_key.is_none(),
            "approveQuote" => has_res && has_key,
            "listQuotes" => r.resource.is_none() && r.idempotency_key.is_none(),
            "quoteOptions" => r.resource.is_none() && r.idempotency_key.is_none() && empty,
            _ => false,
        };
        if !valid {
            return Err(INVALID);
        }
        if r.handle.len() != 43 || !id(&r.handle) {
            return Err(AUTH);
        }
        let s: String = self
            .connect("lab_portal_quote_resolver")?
            .query_one("SELECT portal.quote_session($1)", &[&r.handle])
            .map_err(db)?
            .try_get(0)
            .map_err(db)?;
        if !uuid(&s) {
            return Err(UNAVAILABLE);
        }
        if matches!(op, "listQuotes" | "quoteOptions") {
            let auth = self.authority(&s)?;
            let role = auth.role.as_str();
            let out = if op == "listQuotes" {
                if !matches!(role, "CLIENT_OPERATOR" | "CLIENT_APPROVER") {
                    return Err(DENIED);
                }
                let cursor: PortalCursor = body(r.body)?;
                if (!cursor.before.is_empty() && !id(&cursor.before))
                    || !(1..=20).contains(&cursor.limit)
                {
                    return Err(INVALID);
                }
                let v = self
                    .connect(&auth.login)?
                    .query_one(
                        "SELECT portal.quote_page($1::text::uuid,$2,$3,$4)",
                        &[&s, &role, &cursor.before, &cursor.limit],
                    )
                    .map_err(db)?
                    .try_get(0)
                    .map_err(db)?;
                portal_page(v)?
            } else {
                if role != "CLIENT_OPERATOR" {
                    return Err(DENIED);
                }
                let v = self
                    .connect(&auth.login)?
                    .query_one("SELECT portal.quote_options($1::text::uuid)", &[&s])
                    .map_err(db)?
                    .try_get(0)
                    .map_err(db)?;
                portal_options(v)?
            };
            return Ok(Response {
                status: 200,
                body: out,
            });
        }
        let quotation = matches!(op, "requestQuote" | "getQuote");
        // Existing institutional authorization, source binding, model, RFQ,
        // pricing, idempotency and order engine remain the only write path.
        let mut out = self.handle(Request {
            operation: r.operation,
            token: Some(s),
            idempotency_key: r.idempotency_key,
            resource: r.resource,
            body: r.body,
        })?;
        if quotation {
            out.body = portal_quote_view(out.body)?;
        }
        Ok(out)
    }
}
pub fn run_portal_quotes() {
    let result = (|| {
        let mut input = Vec::new();
        io::stdin()
            .take(4097)
            .read_to_end(&mut input)
            .map_err(|_| INVALID)?;
        if input.len() > 4096 {
            return Err(INVALID);
        }
        let r: PortalQuoteRequest = serde_json::from_slice(&input).map_err(|_| INVALID)?;
        App::from_env()?.handle_portal_quote(r)
    })();
    let reply = result.unwrap_or_else(|Fault(status, code)| Response {
        status,
        body: json!({"code":code}),
    });
    if let Ok(s) = serde_json::to_string(&reply) {
        println!("{s}");
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct WalletPageInput {
    after: String,
    limit: i32,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct WalletProofInput {
    nonce: String,
    signature: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct WalletProofContext {
    message: String,
    public_key: String,
}
fn decode_wallet_hex(s: &str) -> Result<Vec<u8>> {
    if !hash(s) {
        return Err(UNAVAILABLE);
    }
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).map_err(|_| UNAVAILABLE))
        .collect()
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RegistrationInput {
    wallet_ref: String,
    asset: Asset,
    public_key: String,
    case_ref: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RegistrationDecision {
    decision: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct NativeSubmitInput {
    wallet_ref: String,
    chain_id: String,
    address: String,
    case_ref: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct NativeProofInput {
    nonce: String,
    signature: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct NativeChallengeContext {
    tenant: String,
    wallet_ref: String,
    case_ref: String,
    chain_id: String,
    address: String,
    nonce: String,
    expires_at: u64,
    purpose: String,
}
fn decode_native_signature(hex: &str) -> Result<Vec<u8>> {
    if !(hex.len() == 128 || hex.len() == 130) || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(INVALID);
    }
    (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).map_err(|_| INVALID))
        .collect()
}
fn decode_bitcoin_signature(raw: &str) -> Result<Vec<u8>> {
    let text = if raw.len().is_multiple_of(2)
        && raw.len() >= 16
        && raw.bytes().all(|b| b.is_ascii_hexdigit())
        && !raw.starts_with("smp")
        && !raw.starts_with("ful")
    {
        let bytes = (0..raw.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&raw[i..i + 2], 16).map_err(|_| INVALID))
            .collect::<Result<Vec<u8>>>()?;
        String::from_utf8(bytes).map_err(|_| INVALID)?
    } else {
        raw.to_string()
    };
    if !(8..=4096).contains(&text.len())
        || !text
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'/' | b'='))
    {
        return Err(INVALID);
    }
    Ok(text.into_bytes())
}
fn decode_native_signature_for(chain: &str, raw: &str) -> Result<Vec<u8>> {
    if chain.starts_with("bip122:") {
        decode_bitcoin_signature(raw)
    } else {
        decode_native_signature(raw)
    }
}
fn native_challenge(
    ctx: &NativeChallengeContext,
) -> crate::adapters::native_wallet::NativeChallenge {
    crate::adapters::native_wallet::NativeChallenge {
        tenant: ctx.tenant.clone(),
        wallet_ref: ctx.wallet_ref.clone(),
        case_ref: ctx.case_ref.clone(),
        chain_id: ctx.chain_id.clone(),
        address: ctx.address.clone(),
        nonce: ctx.nonce.clone(),
        expires_at: ctx.expires_at,
    }
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct OrderProofContext {
    tenant: String,
    quote: String,
    wallet: String,
    asset: Asset,
    units: String,
    terms_hash: String,
    public_key: String,
    nonce: String,
    expires_at: u64,
}
impl OrderProofContext {
    fn message(&self) -> Result<Vec<u8>> {
        use crate::{adapters::settlement_store::proof_message, domain::wallet::Intent};
        if self.nonce.len() != 43
            || !id(&self.nonce)
            || matches!(self.asset, Asset::Usd | Asset::Cop)
        {
            return Err(UNAVAILABLE);
        }
        let delivery = Amount::parse(self.asset, &self.units).map_err(|_| UNAVAILABLE)?;
        let intent = Intent {
            tenant: self.tenant.clone(),
            quote: self.quote.clone(),
            wallet: self.wallet.clone(),
            nonce: self.nonce.clone(),
            delivery,
            expires_at: self.expires_at,
        };
        proof_message(&intent, &self.terms_hash).map_err(|_| UNAVAILABLE)
    }
}
fn order_id(raw: Option<&str>) -> Result<i64> {
    let raw = raw.ok_or(INVALID)?;
    let order = raw.parse::<i64>().map_err(|_| INVALID)?;
    if order <= 0 || order.to_string() != raw {
        return Err(INVALID);
    }
    Ok(order)
}
fn handle_portal_wallet(r: PortalQuoteRequest) -> Result<Response> {
    use crate::domain::key_control::{valid_ed25519_key, verify_ed25519};
    use aws_lc_rs::rand::{SecureRandom, SystemRandom};
    if r.handle.len() != 43 || !id(&r.handle) {
        return Err(AUTH);
    }
    if r.idempotency_key.is_some() {
        return Err(INVALID);
    }
    let empty = r.body.as_object().is_some_and(|m| m.is_empty());
    let resource = r.resource.as_deref().filter(|x| id(x));
    let (socket, port) = lab_endpoint()?;
    let login = if matches!(
        r.operation.as_str(),
        "registrationReviewPage"
            | "registrationDecide"
            | "nativeReviewPage"
            | "nativeDecide"
            | "nativeRevoke"
            | "nativeHistoricalAudit"
            | "nativeHistoricalAuditRecord"
    ) {
        "lab_portal_wallet_registration_reviewer"
    } else {
        "lab_portal_wallet_verifier"
    };
    let mut c = connect_lab(&socket, port, login)?;
    let h = &r.handle;
    let value: Value = match r.operation.as_str() {
        "walletPage" if r.resource.is_none() => {
            let p: WalletPageInput = body(r.body)?;
            if (!p.after.is_empty() && !id(&p.after)) || !(1..=20).contains(&p.limit) {
                return Err(INVALID);
            }
            c.query_one(
                "SELECT portal.wallet_page($1,$2,$3)",
                &[h, &p.after, &p.limit],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?
        }
        "walletChallenge" if empty => {
            let w = resource.ok_or(INVALID)?;
            let mut nonce = [0u8; 32];
            SystemRandom::new()
                .fill(&mut nonce)
                .map_err(|_| UNAVAILABLE)?;
            let n = URL_SAFE_NO_PAD.encode(nonce);
            c.query_one(
                "SELECT portal.wallet_challenge_issue($1,$2,$3)",
                &[h, &w, &n],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?
        }
        "walletProof" => {
            let w = resource.ok_or(INVALID)?;
            let p: WalletProofInput = body(r.body)?;
            if p.nonce.len() != 43 || !id(&p.nonce) || p.signature.len() != 86 {
                return Err(INVALID);
            }
            let signature = URL_SAFE_NO_PAD.decode(&p.signature).map_err(|_| INVALID)?;
            if signature.len() != 64 {
                return Err(INVALID);
            }
            let mut tx = c.transaction().map_err(db)?;
            let context: Value = tx
                .query_one(
                    "SELECT portal.wallet_challenge_context($1,$2,$3)",
                    &[h, &w, &p.nonce],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?;
            let ctx: WalletProofContext =
                serde_json::from_value(context).map_err(|_| UNAVAILABLE)?;
            let key = decode_wallet_hex(&ctx.public_key)?;
            if !verify_ed25519(&key, ctx.message.as_bytes(), &signature) {
                return Err(POLICY);
            }
            let value = tx
                .query_one(
                    "SELECT portal.wallet_attest($1,$2,$3,$4)",
                    &[h, &w, &p.nonce, &signature],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?;
            tx.commit().map_err(db)?;
            value
        }
        "walletRevoke" if empty => {
            let w = resource.ok_or(INVALID)?;
            c.query_one("SELECT portal.wallet_revoke($1,$2)", &[h, &w])
                .map_err(db)?
                .try_get(0)
                .map_err(db)?
        }
        "registrationPage" | "registrationReviewPage" if r.resource.is_none() => {
            let p: WalletPageInput = body(r.body)?;
            if (!p.after.is_empty() && !id(&p.after)) || !(1..=20).contains(&p.limit) {
                return Err(INVALID);
            }
            let review = r.operation == "registrationReviewPage";
            c.query_one(
                "SELECT portal.registration_page($1,$2,$3,$4)",
                &[h, &p.after, &p.limit, &review],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?
        }
        "registrationSubmit" if r.resource.is_none() => {
            let p: RegistrationInput = body(r.body)?;
            if !id(&p.wallet_ref)
                || !id(&p.case_ref)
                || !hash(&p.public_key)
                || matches!(p.asset, Asset::Usd | Asset::Cop)
            {
                return Err(INVALID);
            }
            let key = decode_wallet_hex(&p.public_key).map_err(|_| INVALID)?;
            if !valid_ed25519_key(&key) {
                return Err(INVALID);
            }
            c.query_one(
                "SELECT portal.registration_submit($1,$2,$3,$4,$5)",
                &[h, &p.wallet_ref, &p.asset.code(), &key, &p.case_ref],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?
        }
        "registrationChallenge" if empty => {
            let w = resource.ok_or(INVALID)?;
            let mut nonce = [0u8; 32];
            SystemRandom::new()
                .fill(&mut nonce)
                .map_err(|_| UNAVAILABLE)?;
            let n = URL_SAFE_NO_PAD.encode(nonce);
            c.query_one(
                "SELECT portal.registration_challenge_issue($1,$2,$3)",
                &[h, &w, &n],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?
        }
        "registrationProof" => {
            let w = resource.ok_or(INVALID)?;
            let p: WalletProofInput = body(r.body)?;
            if p.nonce.len() != 43 || !id(&p.nonce) || p.signature.len() != 86 {
                return Err(INVALID);
            }
            let signature = URL_SAFE_NO_PAD.decode(&p.signature).map_err(|_| INVALID)?;
            if signature.len() != 64 {
                return Err(INVALID);
            }
            let mut tx = c.transaction().map_err(db)?;
            let ctx: Value = tx
                .query_one(
                    "SELECT portal.registration_verify_context($1,$2,$3)",
                    &[h, &w, &p.nonce],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?;
            let ctx: WalletProofContext = serde_json::from_value(ctx).map_err(|_| UNAVAILABLE)?;
            let key = decode_wallet_hex(&ctx.public_key)?;
            if !verify_ed25519(&key, ctx.message.as_bytes(), &signature) {
                return Err(POLICY);
            }
            let value = tx
                .query_one(
                    "SELECT portal.registration_attest($1,$2,$3,$4)",
                    &[h, &w, &p.nonce, &signature],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?;
            tx.commit().map_err(db)?;
            value
        }
        "registrationDecide" => {
            let w = resource.ok_or(INVALID)?;
            let p: RegistrationDecision = body(r.body)?;
            if !matches!(p.decision.as_str(), "APPROVE" | "REJECT") {
                return Err(INVALID);
            }
            c.query_one(
                "SELECT portal.registration_decide($1,$2,$3)",
                &[h, &w, &p.decision],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?
        }
        "orderWalletChallenge" if empty => {
            let order = order_id(resource)?;
            let mut nonce = [0u8; 32];
            SystemRandom::new()
                .fill(&mut nonce)
                .map_err(|_| UNAVAILABLE)?;
            let n = URL_SAFE_NO_PAD.encode(nonce);
            let ctx: Value = c
                .query_one(
                    "SELECT portal.order_wallet_issue($1,$2,$3)",
                    &[h, &order, &n],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?;
            let ctx: OrderProofContext = serde_json::from_value(ctx).map_err(|_| UNAVAILABLE)?;
            let signing_bytes = URL_SAFE_NO_PAD.encode(ctx.message()?);
            json!({"order_id":order.to_string(),"nonce":ctx.nonce,"expires_at":ctx.expires_at,"signing_bytes":signing_bytes,"mode":"LAB_ONLY","transfer_allowed":false})
        }
        "orderWalletProof" => {
            let order = order_id(resource)?;
            let p: WalletProofInput = body(r.body)?;
            if p.nonce.len() != 43 || !id(&p.nonce) || p.signature.len() != 86 {
                return Err(INVALID);
            }
            let signature = URL_SAFE_NO_PAD.decode(&p.signature).map_err(|_| INVALID)?;
            if signature.len() != 64 {
                return Err(INVALID);
            }
            let mut tx = c.transaction().map_err(db)?;
            let ctx: Value = tx
                .query_one(
                    "SELECT portal.order_wallet_verify_context($1,$2,$3)",
                    &[h, &order, &p.nonce],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?;
            let ctx: OrderProofContext = serde_json::from_value(ctx).map_err(|_| UNAVAILABLE)?;
            if ctx.nonce != p.nonce {
                return Err(UNAVAILABLE);
            }
            let key = decode_wallet_hex(&ctx.public_key)?;
            if !verify_ed25519(&key, &ctx.message()?, &signature) {
                return Err(POLICY);
            }
            let value = tx
                .query_one(
                    "SELECT portal.order_wallet_attest($1,$2,$3,$4)",
                    &[h, &order, &p.nonce, &signature],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?;
            tx.commit().map_err(db)?;
            value
        }
        "fundingInstruction" if empty => {
            let order = order_id(resource)?;
            c.query_one("SELECT portal.funding_instruction($1,$2)", &[h, &order])
                .map_err(db)?
                .try_get(0)
                .map_err(db)?
        }
        "nativePage" | "nativeReviewPage" if r.resource.is_none() => {
            let p: WalletPageInput = body(r.body)?;
            if (!p.after.is_empty() && !id(&p.after)) || !(1..=20).contains(&p.limit) {
                return Err(INVALID);
            }
            let review = r.operation == "nativeReviewPage";
            c.query_one(
                "SELECT portal.native_page($1,$2,$3,$4)",
                &[h, &p.after, &p.limit, &review],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?
        }
        "nativeSubmit" if r.resource.is_none() => {
            use crate::adapters::native_wallet::canonical_address;
            let p: NativeSubmitInput = body(r.body)?;
            if !id(&p.wallet_ref) || !id(&p.case_ref) {
                return Err(INVALID);
            }
            let address = canonical_address(&p.chain_id, &p.address).map_err(|_| INVALID)?;
            c.query_one(
                "SELECT portal.native_submit($1,$2,$3,$4,$5)",
                &[h, &p.wallet_ref, &p.chain_id, &address, &p.case_ref],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?
        }
        "nativeChallenge" | "nativeRenew" | "nativeReattest" if empty => {
            let w = resource.ok_or(INVALID)?;
            let purpose = match r.operation.as_str() {
                "nativeRenew" => "RENEWAL",
                "nativeReattest" => "REATTEST",
                _ => "PROOF",
            };
            let mut nonce = [0u8; 32];
            SystemRandom::new()
                .fill(&mut nonce)
                .map_err(|_| UNAVAILABLE)?;
            let n = URL_SAFE_NO_PAD.encode(nonce);
            let ctx: NativeChallengeContext = serde_json::from_value(
                c.query_one(
                    "SELECT portal.native_issue($1,$2,$3,$4)",
                    &[h, &w, &n, &purpose],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?,
            )
            .map_err(|_| UNAVAILABLE)?;
            let message = native_challenge(&ctx).message().map_err(|_| UNAVAILABLE)?;
            json!({"nonce":ctx.nonce,"expires_at":ctx.expires_at,"message":message,"purpose":ctx.purpose,"mode":"LAB_ONLY","real_funds":false})
        }
        "nativeProof" => {
            use crate::adapters::native_wallet::verify_control;
            let w = resource.ok_or(INVALID)?;
            let p: NativeProofInput = body(r.body)?;
            if p.nonce.len() != 43 || !id(&p.nonce) {
                return Err(INVALID);
            }
            let mut tx = c.transaction().map_err(db)?;
            let ctx: NativeChallengeContext = serde_json::from_value(
                tx.query_one(
                    "SELECT portal.native_verify_context($1,$2,$3)",
                    &[h, &w, &p.nonce],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?,
            )
            .map_err(|_| UNAVAILABLE)?;
            if ctx.nonce != p.nonce || ctx.wallet_ref != w {
                return Err(UNAVAILABLE);
            }
            let signature = decode_native_signature_for(&ctx.chain_id, &p.signature)?;
            verify_control(&native_challenge(&ctx), &signature, now()?).map_err(|_| POLICY)?;
            let value = tx
                .query_one(
                    "SELECT portal.native_attest($1,$2,$3,$4)",
                    &[h, &w, &p.nonce, &signature],
                )
                .map_err(db)?
                .try_get(0)
                .map_err(db)?;
            tx.commit().map_err(db)?;
            value
        }
        "nativeDecide" => {
            let w = resource.ok_or(INVALID)?;
            let p: RegistrationDecision = body(r.body)?;
            if !matches!(p.decision.as_str(), "APPROVE" | "REJECT") {
                return Err(INVALID);
            }
            c.query_one(
                "SELECT portal.native_decide($1,$2,$3)",
                &[h, &w, &p.decision],
            )
            .map_err(db)?
            .try_get(0)
            .map_err(db)?
        }
        "nativeRevoke" if empty => {
            let w = resource.ok_or(INVALID)?;
            c.query_one("SELECT portal.native_revoke($1,$2)", &[h, &w])
                .map_err(db)?
                .try_get(0)
                .map_err(db)?
        }
        "nativeHistoricalAudit" if r.resource.is_none() && empty => c
            .query_one("SELECT portal.native_historical_audit($1)", &[h])
            .map_err(db)?
            .try_get(0)
            .map_err(db)?,
        "nativeHistoricalAuditRecord" if r.resource.is_none() && empty => c
            .query_one("SELECT portal.native_historical_audit_record($1)", &[h])
            .map_err(db)?
            .try_get(0)
            .map_err(db)?,
        _ => return Err(INVALID),
    };
    Ok(Response {
        status: 200,
        body: value,
    })
}
pub fn run_portal_wallets() {
    let result = (|| {
        let mut input = Vec::new();
        io::stdin()
            .take(4097)
            .read_to_end(&mut input)
            .map_err(|_| INVALID)?;
        if input.len() > 4096 {
            return Err(INVALID);
        }
        let r: PortalQuoteRequest = serde_json::from_slice(&input).map_err(|_| INVALID)?;
        handle_portal_wallet(r)
    })();
    let reply = result.unwrap_or_else(|Fault(status, code)| Response {
        status,
        body: json!({"code":code}),
    });
    if let Ok(serialized) = serde_json::to_string(&reply) {
        println!("{serialized}");
    }
}

fn simulate(
    principal: Amount,
    target: Asset,
    curve: &AcceptanceCurve,
    secret: &[u8; 32],
) -> Result<Selection> {
    if !matches!(principal.asset(), Asset::Usd | Asset::Cop)
        || !matches!(
            target,
            Asset::UsdcEthereum | Asset::UsdtEthereum | Asset::UsdtTron
        )
        || principal.units() == 0
    {
        return Err(INVALID);
    }
    let (n, d) = if principal.asset() == Asset::Usd {
        (10000, 1)
    } else {
        (5, 2)
    };
    let delivery = principal.convert(target, n, d).map_err(|_| POLICY)?;
    if delivery.units() == 0 {
        return Err(POLICY);
    }
    let now = now()?;
    let mut sources = TrustedSyntheticSources::new();
    let mut offers = Vec::new();
    let master = hmac::Key::new(hmac::HMAC_SHA256, secret);
    for (index, provider) in [
        LabProvider::Hashflow,
        LabProvider::ZeroX,
        LabProvider::Cow,
        LabProvider::OneInch,
        LabProvider::Otc,
    ]
    .into_iter()
    .enumerate()
    {
        let label = format!("lab-provider-{index}");
        let tag = hmac::sign(&master, label.as_bytes());
        sources
            .add(provider, tag.as_ref())
            .map_err(|_| UNAVAILABLE)?;
        let signer = SyntheticSigner::new(provider, tag.as_ref()).map_err(|_| UNAVAILABLE)?;
        let cost = principal.fee(16 + index as u16).map_err(|_| POLICY)?;
        offers.push(
            signer
                .sign(Offer {
                    provider,
                    id: label,
                    principal,
                    delivery,
                    capacity: principal,
                    execution_cost: cost,
                    network_cost: Amount::new(principal.asset(), 0),
                    other_cost: Amount::new(principal.asset(), 0),
                    observed_at: now,
                    expires_at: now + 180,
                    slippage_bps: 10,
                    deviation_bps: 10,
                    risk_bps: 20,
                })
                .map_err(|_| POLICY)?,
        );
    }
    select(
        &sources,
        &offers,
        RouteRequest {
            principal,
            target,
            risk: RiskPolicy {
                maximum_age_secs: 20,
                max_slippage_bps: 20,
                max_deviation_bps: 20,
                max_risk_bps: 100,
                max_cost: principal.fee(30).map_err(|_| POLICY)?,
                min_delivery: delivery,
            },
            fee: FeePolicy {
                version: 1,
                minimum_bps: 100,
                standard_bps: 160,
                maximum_bps: 300,
            },
            curve,
            now,
        },
    )
    .map_err(|_| POLICY)
}
pub fn run() {
    let result = (|| {
        let mut input = Vec::new();
        io::stdin()
            .take(32769)
            .read_to_end(&mut input)
            .map_err(|_| INVALID)?;
        if input.len() > 32768 {
            return Err(INVALID);
        }
        let request: Request = serde_json::from_slice(&input).map_err(|_| INVALID)?;
        App::from_env()?.handle(request)
    })();
    let reply = result.unwrap_or_else(|Fault(status, code)| Response {
        status,
        body: json!({"code":code}),
    });
    if let Ok(s) = serde_json::to_string(&reply) {
        println!("{s}")
    }
}

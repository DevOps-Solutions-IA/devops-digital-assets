#!/usr/bin/env python3
"""U03E HTTP: integrated portal surfaces over one authentic laboratory."""
import json, os, subprocess, time, urllib.error, urllib.request
from pathlib import Path

root = Path.cwd()
assert (root / "scripts/projectctl.py").is_file() and (root / "governance/PROJECT.json").is_file()
assert Path(os.environ["PGHOST"]).resolve().is_relative_to(root / "target")
URL = "http://127.0.0.1:55502"
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))
FORBIDDEN = (
    "estimated_own_cost", "income_tax", '"net"', '"route"', '"journal"',
    '"ica"', '"gmf"', "source_name", "terms_hash", "observed_at", "bank_event",
)
count = 0


def sql(q):
    return subprocess.check_output(
        ["/usr/lib/postgresql/18/bin/psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1", "-c", q],
        text=True, timeout=8,
    ).strip()


def call(path, handle=None, data=None, expected=200, origin=URL, extra=None):
    global count
    headers = {"Origin": origin, **(extra or {})}
    if handle:
        headers["Cookie"] = "dda_web=" + handle * 43
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(
        URL + path,
        data=json.dumps(data).encode() if data is not None else None,
        headers=headers,
    )
    try:
        res = OPENER.open(req, timeout=22)
    except urllib.error.HTTPError as exc:
        res = exc
    with res:
        status = res.status
        obj = json.loads(res.read())
        assert res.headers.get("Cache-Control") == "no-store"
    assert status == expected, (path, status, expected, obj.get("code"))
    dumped = json.dumps(obj)
    for leak in FORBIDDEN:
        assert leak not in dumped, (path, leak)
    count += 1
    return obj


sql(
    "UPDATE identity.auth_session SET mfa_verified_at=clock_timestamp() "
    "WHERE session_id IN ('00000000-0000-0000-0000-000000000011',"
    "'00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000013')"
)
call("/portal-api/client/overview", expected=401)
overview = call("/portal-api/client/overview", "o")
assert overview["mode"] == "LAB_ONLY" and overview["real_funds"] is False
assert int(overview["approved_order_count"]) >= 2
call("/portal-api/client/orders?before=0&limit=5", "o", expected=403)
orders = call("/portal-api/client/orders?before=0&limit=1", "a")
assert len(orders["items"]) == 1 and orders.get("next_before")
nxt = call("/portal-api/client/orders?before=" + orders["next_before"] + "&limit=1", "a")
assert len(nxt["items"]) == 1 and nxt["items"][0]["order_id"] != orders["items"][0]["order_id"]
assert call("/portal-api/client/orders?before=0&limit=5", "b")["items"]
quotes = call("/portal-api/client/quotes?before=&limit=5", "o")
assert set(quotes) == {"items", "next_before"}
wallets = call("/portal-api/client/wallets?after=&limit=10", "a")
assert wallets["mode"] == "LAB_ONLY"
native = call("/portal-api/client/native-wallets?after=&limit=10", "o")
assert native["mode"] == "LAB_ONLY"

fund_oid = sql("SELECT order_id FROM orders.approved_order WHERE tenant_id='a' AND quote_id='portal-a-1'")
assert fund_oid.isdigit()
call("/portal-api/client/orders/" + fund_oid + "/funding", "o", expected=403)
before = call("/portal-api/client/orders/" + fund_oid + "/funding", "a")
assert before["transfer_allowed"] is False and before["mode"] == "LAB_ONLY"
assert "observed_at" not in before
sql("SET SESSION AUTHORIZATION lab_bank_observer; SELECT settlement.bind_funding(" + fund_oid + ",'u03e-live-reference')")
after = call("/portal-api/client/orders/" + fund_oid + "/funding", "a")
assert after["reference"] == "u03e-live-reference"
assert after["order_id"] == before["order_id"]
epoch = str(int(time.time()) - 301)
try:
    sql(
        "SET SESSION AUTHORIZATION lab_bank_observer; "
        "SELECT settlement.record_bank('u03e-live-reference','u03e-stale',1,'PENDING','USD','10000',"
        + epoch + ",decode(repeat('07',32),'hex'))"
    )
    raise AssertionError("stale bank observation was admitted")
except subprocess.CalledProcessError:
    pass
assert sql("SELECT count(*) FROM settlement.bank_event WHERE event_id='u03e-stale'") == "0"
fresh = str(int(time.time()))
sql(
    "SET SESSION AUTHORIZATION lab_bank_observer; "
    "SELECT settlement.record_bank('u03e-live-reference','u03e-pending',1,'PENDING','USD','10000',"
    + fresh + ",decode(repeat('07',32),'hex'))"
)
current = call("/portal-api/client/orders/" + fund_oid + "/funding", "a")
assert current["reference"] == "u03e-live-reference"
assert set(current) >= {"order_id", "quote_id", "wallet_ref", "principal_units", "reference", "expires_at", "order_proof_active"}
call("/portal-api/client/orders/" + fund_oid + "/funding", "b", expected=403)

doc_oid = sql("SELECT order_id FROM settlement.reconciliation WHERE tenant_id='a'")
page1 = call("/portal-api/client/documents?before=&limit=1", "a")
assert len(page1["items"]) == 1 and page1["next_before"]
page2 = call("/portal-api/client/documents?before=" + page1["next_before"] + "&limit=1", "a")
assert len(page2["items"]) == 1
assert (page1["items"][0]["order_id"], page1["items"][0]["kind"]) != (page2["items"][0]["order_id"], page2["items"][0]["kind"])
call("/portal-api/client/documents?before=&limit=5", "o", expected=403)
assert call("/portal-api/client/documents?before=&limit=5", "b")["items"] == []
hist = call("/portal-api/client/orders/" + doc_oid + "/history", "a")
assert hist["compensated"] is True and len(hist["documents"]) == 2
assert all(set(line) == {"kind", "status", "amount", "original_amount", "corrected"} for line in hist["statements"])
call("/portal-api/client/orders/" + doc_oid + "/history", "b", expected=404)
call(
    "/portal-api/admin/native-wallets/historical-audit",
    "j",
    origin="http://127.0.0.1:9999",
    expected=403,
)
print("PASS U03E HTTP integrated dashboard, pagination, funding snapshot freshness, documents, history, tenant isolation", count, flush=True)

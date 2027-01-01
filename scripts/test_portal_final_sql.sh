#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PG=/usr/lib/postgresql/18/bin
umask 077
df -h "$ROOT" | tail -1
LAB=$(mktemp -d "$PWD/target/pg-portal-final.XXXXXX")
chmod 700 "$LAB"; mkdir "$LAB/socket"
cleanup(){ if test -f "$LAB/data/postmaster.pid"; then "$PG/pg_ctl" -D "$LAB/data" -m fast -w stop; fi; }
trap cleanup EXIT
"$PG/initdb" -D "$LAB/data" --auth-local=peer --auth-host=reject --no-locale --encoding=UTF8 > "$LAB/initdb.log" 2>&1
u=$(id -un); [[ "$u" =~ ^[a-zA-Z0-9_-]+$ ]]
printf 'local replication all peer map=dda_lab\nlocal all all peer map=dda_lab\nhost all all 0.0.0.0/0 reject\nhost all all ::0/0 reject\n' > "$LAB/data/pg_hba.conf"
for role in "$u" lab_observer lab_portal_wallet_registration_reviewer lab_portal_wallet_verifier lab_oidc_broker lab_web_runtime lab_api_resolver lab_bank_statement lab_provider_statement lab_source_a lab_quote_source lab_client_op lab_client_approver lab_client_other lab_review_a lab_wallet_verifier; do printf 'dda_lab %s %s\n' "$u" "$role"; done > "$LAB/data/pg_ident.conf"
"$PG/pg_ctl" -D "$LAB/data" -l "$LAB/postgres.log" -o "-k $LAB/socket -h '' -p 55512" -w start
export PGHOST="$LAB/socket" PGPORT=55512 PGDATABASE=postgres
for f in database/migrations/0001_ledger.sql database/tests/ledger.sql database/migrations/0002_restricted_ledger.sql database/tests/restricted_ledger.sql database/migrations/0003_compliance_review.sql database/tests/compliance_review.sql database/migrations/0004_oidc_session_binding.sql database/migrations/0005_compliance_intent.sql database/tests/compliance_intent.sql database/migrations/0006_order_approval.sql database/tests/order_approval_fixture.sql database/migrations/0007_lab_funding_settlement.sql database/tests/settlement_fixture.sql database/migrations/0008_lab_lifecycle.sql database/migrations/0009_lab_policy_registry.sql database/migrations/0010_financial_audit.sql database/migrations/0011_financial_replay_documents.sql database/migrations/0012_local_controls.sql database/migrations/0013_statements.sql database/tests/statement_fixture.sql database/migrations/0014_statement_review.sql database/migrations/0015_refresh_authority.sql database/migrations/0016_login_wait.sql database/migrations/0017_adverse_statement.sql database/migrations/0018_institutional_api.sql database/tests/institutional_fixture.sql database/migrations/0019_observability.sql database/migrations/0020_web_session.sql; do "$PG/psql" -X -At -v ON_ERROR_STOP=1 -f "$f"; done
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/portal_u03a_fixture.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0021_portal_read.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0022_portal_quotes.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/portal_u03b_fixture.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0023_portal_wallets.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/portal_u03c_fixture.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0024_portal_order_wallet_proof.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/portal_u03c_order_fixture.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0025_portal_wallet_registration.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/portal_u03c_registration_fixture.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0026_portal_native_wallets.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/portal_native_wallet_fixture.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0027_portal_documents.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0028_portal_native_revalidation.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0029_portal_effective_history.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/migrations/0030_portal_native_bip322.sql
python3 scripts/check_portal_contracts.py
"$PG/psql" -X -v ON_ERROR_STOP=1 -f database/tests/portal_final_r01_r04.sql
"$PG/psql" -X -v ON_ERROR_STOP=1 -f database/tests/portal_final_r03.sql
python3 - "$LAB" <<'PY'
import os, subprocess, threading, time
pg = "/usr/lib/postgresql/18/bin/psql"
env = os.environ.copy()
def sql(q):
    return subprocess.check_output([pg, "-X", "-qAt", "-v", "ON_ERROR_STOP=1", "-c", q], text=True, env=env, timeout=8).strip()
# Restore KYB after SQL gates, then race a new adverse assessment against persist.
sql("SET SESSION AUTHORIZATION lab_source_a; SELECT compliance.record_synthetic('order-case','{\"organization\":\"CLEAR\",\"beneficiaries\":\"CLEAR\",\"sanctions\":\"CLEAR\",\"source_of_funds\":\"CLEAR\"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour');")
aid = sql("SELECT max(assessment_id) FROM compliance.assessment WHERE tenant_id='a' AND case_ref='order-case'")
sql(f"SET SESSION AUTHORIZATION lab_review_a; SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',{aid},'APPROVE');")
sql("INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at) VALUES ('00000000-0000-0000-0000-000000000306','a','op',now()-interval '1 minute',now()+interval '1 hour',now()-interval '20 seconds');")
sql("SET SESSION AUTHORIZATION lab_oidc_broker; SELECT identity.bind_web_session(repeat('Y',43),'00000000-0000-0000-0000-000000000306');")
sql("SET SESSION AUTHORIZATION lab_portal_wallet_verifier; SELECT portal.native_submit(repeat('Y',43),'r01-race','eip155:11155111','0x0000000000000000000000000000000000000031','order-case'); SELECT portal.native_issue(repeat('Y',43),'r01-race',repeat('R',43),'PROOF');")
errors = []
def attest():
    try:
        sql("SET SESSION AUTHORIZATION lab_portal_wallet_verifier; SELECT portal.native_attest(repeat('Y',43),'r01-race',repeat('R',43),decode(repeat('31',65),'hex'));")
    except subprocess.CalledProcessError as exc:
        errors.append(exc.returncode)
def adverse():
    time.sleep(0.05)
    sql("SET SESSION AUTHORIZATION lab_source_a; SELECT compliance.record_synthetic('order-case','{\"organization\":\"ADVERSE\",\"beneficiaries\":\"CLEAR\",\"sanctions\":\"CLEAR\",\"source_of_funds\":\"CLEAR\"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour');")
t1 = threading.Thread(target=attest); t2 = threading.Thread(target=adverse)
t1.start(); t2.start(); t1.join(); t2.join()
count = sql("SELECT count(*) FROM portal.native_attestation WHERE wallet_ref='r01-race'")
latest = sql("SELECT verdict FROM compliance.assessment WHERE tenant_id='a' AND case_ref='order-case' ORDER BY assessment_id DESC LIMIT 1")
if count not in ("0", "1"):
    raise SystemExit("race produced unexpected attestation count")
attest_at = sql("SELECT verified_at FROM portal.native_attestation WHERE wallet_ref='r01-race'")
adverse_at = sql("SELECT observed_at FROM compliance.assessment WHERE tenant_id='a' AND case_ref='order-case' ORDER BY assessment_id DESC LIMIT 1")
linearization = "none"
if count == "1":
    attest_xmin = int(sql("SELECT xmin::text::bigint FROM portal.native_attestation WHERE wallet_ref='r01-race'"))
    adverse_xmin = int(sql("SELECT xmin::text::bigint FROM compliance.assessment WHERE tenant_id='a' AND case_ref='order-case' ORDER BY assessment_id DESC LIMIT 1"))
    if attest_xmin >= adverse_xmin:
        raise SystemExit("TOCTOU persist after adverse assessment commit")
    linearization = "persist-first"
elif count == "0":
    if not errors:
        raise SystemExit("fail-closed race persisted nothing without an attest error")
    linearization = "kyb-first"
# After the adverse commit, new work must fail closed regardless of linearization.
try:
    sql("SET SESSION AUTHORIZATION lab_portal_wallet_verifier; SELECT portal.native_submit(repeat('Y',43),'r01-race-after','eip155:11155111','0x0000000000000000000000000000000000000032','order-case');")
    raise SystemExit("submit succeeded after adverse assessment")
except subprocess.CalledProcessError:
    pass
print("PASS r01 concurrency", {"attestations": count, "latest": latest, "attest_errors": errors, "linearization": linearization, "attest_at": attest_at, "adverse_at": adverse_at})
# Forced KYB-first: adverse committed before persist must yield zero attestations.
sql("SET SESSION AUTHORIZATION lab_source_a; SELECT compliance.record_synthetic('order-case','{\"organization\":\"CLEAR\",\"beneficiaries\":\"CLEAR\",\"sanctions\":\"CLEAR\",\"source_of_funds\":\"CLEAR\"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour');")
aid = sql("SELECT max(assessment_id) FROM compliance.assessment WHERE tenant_id='a' AND case_ref='order-case'")
sql(f"SET SESSION AUTHORIZATION lab_review_a; SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',{aid},'APPROVE');")
sql("SET SESSION AUTHORIZATION lab_portal_wallet_verifier; SELECT portal.native_submit(repeat('Y',43),'r01-kyb-first','eip155:11155111','0x0000000000000000000000000000000000000033','order-case'); SELECT portal.native_issue(repeat('Y',43),'r01-kyb-first',repeat('S',43),'PROOF');")
sql("SET SESSION AUTHORIZATION lab_source_a; SELECT compliance.record_synthetic('order-case','{\"organization\":\"ADVERSE\",\"beneficiaries\":\"CLEAR\",\"sanctions\":\"CLEAR\",\"source_of_funds\":\"CLEAR\"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour');")
try:
    sql("SET SESSION AUTHORIZATION lab_portal_wallet_verifier; SELECT portal.native_attest(repeat('Y',43),'r01-kyb-first',repeat('S',43),decode(repeat('33',65),'hex'));")
    raise SystemExit("persist succeeded after committed adverse assessment")
except subprocess.CalledProcessError:
    pass
if sql("SELECT count(*) FROM portal.native_attestation WHERE wallet_ref='r01-kyb-first'") != "0":
    raise SystemExit("KYB-first persist leaked an attestation")
print("PASS r01 kyb-first fail-closed")
before = sql("SELECT count(*) FROM portal.native_historical_audit")
def record():
    sql("SET SESSION AUTHORIZATION lab_portal_wallet_registration_reviewer; SELECT portal.native_historical_audit_record(repeat('j',43));")
threads = [threading.Thread(target=record) for _ in range(2)]
for t in threads: t.start()
for t in threads: t.join()
after = sql("SELECT count(*) FROM portal.native_historical_audit")
distinct = sql("SELECT count(*) FROM (SELECT DISTINCT tenant_id,source_kind,wallet_ref,finding FROM portal.native_historical_audit) q")
if after != distinct:
    raise SystemExit("concurrent historical audit duplicated rows")
print("PASS r04 concurrent record", {"before": before, "after": after})
PY
"$PG/psql" -X -v ON_ERROR_STOP=1 -f database/tests/portal_bip322_registry.sql
echo "PASS F02 final SQL gates R01-R04"
echo "Isolated laboratory retained: $LAB"

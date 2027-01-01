#!/usr/bin/env bash
# Reproduce R01-R04 on the authorized F02 baseline before any fix.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"
PG=/usr/lib/postgresql/18/bin
umask 077
LAB=$(mktemp -d "$PWD/target/pg-f02-final-baseline.XXXXXX")
chmod 700 "$LAB"; mkdir "$LAB/socket"
cleanup(){ if test -f "$LAB/data/postmaster.pid"; then "$PG/pg_ctl" -D "$LAB/data" -m fast -w stop >/dev/null; fi; }
trap cleanup EXIT
"$PG/initdb" -D "$LAB/data" --auth-local=peer --auth-host=reject --no-locale --encoding=UTF8 > "$LAB/initdb.log" 2>&1
u=$(id -un)
printf 'local replication all peer map=dda_lab\nlocal all all peer map=dda_lab\nhost all all 0.0.0.0/0 reject\nhost all all ::0/0 reject\n' > "$LAB/data/pg_hba.conf"
for role in "$u" lab_observer lab_portal_wallet_registration_reviewer lab_portal_wallet_verifier lab_oidc_broker lab_web_runtime lab_api_resolver lab_bank_statement lab_provider_statement lab_source_a lab_quote_source lab_client_op lab_client_approver lab_client_other lab_review_a lab_wallet_verifier; do printf 'dda_lab %s %s\n' "$u" "$role"; done > "$LAB/data/pg_ident.conf"
"$PG/pg_ctl" -D "$LAB/data" -l "$LAB/postgres.log" -o "-k $LAB/socket -h '' -p 55511" -w start >/dev/null
export PGHOST="$LAB/socket" PGPORT=55511 PGDATABASE=postgres
psql="$PG/psql -X -At -v ON_ERROR_STOP=1"
for f in database/migrations/0001_ledger.sql database/tests/ledger.sql database/migrations/0002_restricted_ledger.sql database/tests/restricted_ledger.sql database/migrations/0003_compliance_review.sql database/tests/compliance_review.sql database/migrations/0004_oidc_session_binding.sql database/migrations/0005_compliance_intent.sql database/tests/compliance_intent.sql database/migrations/0006_order_approval.sql database/tests/order_approval_fixture.sql database/migrations/0007_lab_funding_settlement.sql database/tests/settlement_fixture.sql database/migrations/0008_lab_lifecycle.sql database/migrations/0009_lab_policy_registry.sql database/migrations/0010_financial_audit.sql database/migrations/0011_financial_replay_documents.sql database/migrations/0012_local_controls.sql database/migrations/0013_statements.sql database/tests/statement_fixture.sql database/migrations/0014_statement_review.sql database/migrations/0015_refresh_authority.sql database/migrations/0016_login_wait.sql database/migrations/0017_adverse_statement.sql database/migrations/0018_institutional_api.sql database/tests/institutional_fixture.sql database/migrations/0019_observability.sql database/migrations/0020_web_session.sql; do $psql -f "$f" >/dev/null; done
$psql -f database/tests/portal_u03a_fixture.sql >/dev/null
$psql -f database/migrations/0021_portal_read.sql >/dev/null
$psql -f database/migrations/0022_portal_quotes.sql >/dev/null
$psql -f database/tests/portal_u03b_fixture.sql >/dev/null
$psql -f database/migrations/0023_portal_wallets.sql >/dev/null
$psql -f database/tests/portal_u03c_fixture.sql >/dev/null
$psql -f database/migrations/0024_portal_order_wallet_proof.sql >/dev/null
$psql -f database/tests/portal_u03c_order_fixture.sql >/dev/null
$psql -f database/migrations/0025_portal_wallet_registration.sql >/dev/null
$psql -f database/tests/portal_u03c_registration_fixture.sql >/dev/null
$psql -f database/migrations/0026_portal_native_wallets.sql >/dev/null
$psql -f database/tests/portal_native_wallet_fixture.sql >/dev/null
$psql -f database/migrations/0027_portal_documents.sql >/dev/null
echo "BASELINE_LAB $LAB"
$psql -c "SELECT pg_get_functiondef('portal.native_verify_context(text,text,text)'::regprocedure)"
echo '---ORDER_HISTORY---'
$psql -c "SELECT pg_get_functiondef('portal.order_history(text,bigint)'::regprocedure)"
echo '---HISTORICAL_AUDIT---'
$psql -c "SELECT pg_get_functiondef('portal.native_historical_audit(text)'::regprocedure)"
echo '---UNIQUE_AUDIT---'
$psql -c "SELECT indexdef FROM pg_indexes WHERE tablename='native_historical_audit'"
echo '---R01_RUNTIME---'
$psql <<'SQL'
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('o',43),'repro-r01','eip155:11155111','0x0000000000000000000000000000000000000001','order-case');
SELECT portal.native_issue(repeat('o',43),'repro-r01',repeat('n',43),'PROOF');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('order-case','{"organization":"ADVERSE","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_attest(repeat('o',43),'repro-r01',repeat('n',43),decode(repeat('11',65),'hex'));
RESET SESSION AUTHORIZATION;
SELECT count(*) AS r01_persisted FROM portal.native_attestation WHERE wallet_ref='repro-r01';
SQL
echo '---R02_RUNTIME---'
$psql <<'SQL'
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('order-case','{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour') AS aid;
RESET SESSION AUTHORIZATION;
SQL
AID=$($psql -c "SELECT max(assessment_id) FROM compliance.assessment WHERE tenant_id='a' AND case_ref='order-case'")
$psql -c "SET SESSION AUTHORIZATION lab_review_a; SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',$AID,'APPROVE');"
$psql <<'SQL'
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('o',43),'repro-r02','eip155:11155111','0x0000000000000000000000000000000000000002','order-case');
SQL
$psql <<SQL
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_issue(repeat('o',43),'repro-r02',repeat('p',43),'PROOF');
SELECT portal.native_attest(repeat('o',43),'repro-r02',repeat('p',43),decode(repeat('22',65),'hex'));
SELECT portal.native_issue(repeat('o',43),'repro-r02',repeat('q',43),'RENEWAL');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_registration_reviewer;
SELECT portal.native_decide(repeat('j',43),'repro-r02','REJECT');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_attest(repeat('o',43),'repro-r02',repeat('q',43),decode(repeat('33',65),'hex'));
RESET SESSION AUTHORIZATION;
SELECT portal.native_status('a','repro-r02') AS r02_status, count(*) AS r02_attestations FROM portal.native_attestation WHERE wallet_ref='repro-r02';
SQL
echo '---R04_RUNTIME---'
$psql <<'SQL'
SELECT count(*) AS audit_before FROM portal.native_historical_audit;
SET SESSION AUTHORIZATION lab_portal_wallet_registration_reviewer;
SELECT portal.native_historical_audit(repeat('j',43));
RESET SESSION AUTHORIZATION;
SELECT count(*) AS audit_after_get FROM portal.native_historical_audit;
SQL
echo "RETAINED $LAB"

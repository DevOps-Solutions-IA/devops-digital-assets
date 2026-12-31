#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
test -e "$ROOT/.git"
test -f "$ROOT/scripts/projectctl.py"
test -f "$ROOT/governance/PROJECT.json"
PG=/usr/lib/postgresql/18/bin
LAB=$(mktemp -d "$PWD/target/pg-financial-closure.XXXXXX")
chmod 700 "$LAB"; mkdir "$LAB/socket"
cleanup(){ if test -f "$LAB/data/postmaster.pid"; then "$PG/pg_ctl" -D "$LAB/data" -m fast -w stop; fi; }
trap cleanup EXIT
"$PG/initdb" -D "$LAB/data" --auth-local=peer --auth-host=reject --no-locale --encoding=UTF8 > "$LAB/initdb.log" 2>&1
u=$(id -un); [[ "$u" =~ ^[a-zA-Z0-9_-]+$ ]]
printf 'local all all peer map=dda_lab\nhost all all 0.0.0.0/0 reject\nhost all all ::0/0 reject\n' > "$LAB/data/pg_hba.conf"
for role in "$u" lab_oidc_broker lab_bank_statement lab_provider_statement lab_fin_a lab_fin_b lab_source_a lab_quote_source lab_client_op lab_client_approver lab_client_other lab_review_a lab_wallet_verifier lab_bank_observer lab_settler lab_audit_a; do printf 'dda_lab %s %s\n' "$u" "$role"; done > "$LAB/data/pg_ident.conf"
"$PG/pg_ctl" -D "$LAB/data" -l "$LAB/postgres.log" -o "-k $LAB/socket -h '' -p 55490" -w start
export PGHOST="$LAB/socket" PGPORT=55490 PGDATABASE=postgres DDA_LAB_SOCKET="$LAB/socket" DDA_LAB_ADMIN="$u"
for f in database/migrations/0001_ledger.sql database/tests/ledger.sql database/migrations/0002_restricted_ledger.sql database/tests/restricted_ledger.sql database/migrations/0003_compliance_review.sql database/tests/compliance_review.sql database/migrations/0004_oidc_session_binding.sql database/migrations/0005_compliance_intent.sql database/tests/compliance_intent.sql database/migrations/0006_order_approval.sql database/tests/order_approval_fixture.sql database/migrations/0007_lab_funding_settlement.sql database/tests/settlement_fixture.sql database/migrations/0008_lab_lifecycle.sql database/migrations/0009_lab_policy_registry.sql database/migrations/0010_financial_audit.sql database/migrations/0011_financial_replay_documents.sql database/migrations/0012_local_controls.sql database/migrations/0013_statements.sql database/tests/statement_fixture.sql database/migrations/0014_statement_review.sql database/migrations/0015_refresh_authority.sql database/migrations/0016_login_wait.sql database/migrations/0017_adverse_statement.sql; do "$PG/psql" -X -At -v ON_ERROR_STOP=1 -f "$f"; done
if [[ "${DDA_B19_FULL_SCHEMA:-0}" == 1 ]]; then
 for f in database/migrations/0018_institutional_api.sql database/migrations/0019_observability.sql; do "$PG/psql" -X -At -v ON_ERROR_STOP=1 -f "$f"; done
 echo "B19 latest schema: all 19 migrations applied before financial lifecycle tests"
fi
cargo test --locked --offline --test settlement_flow -- --ignored --nocapture
cargo test --locked --offline --test lifecycle_integrated -- --ignored --nocapture
export DDA_ORDER_LAB_PORT=55490
cargo test --locked --offline --test order_approval -- --ignored --nocapture
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/financial_audit.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/financial_controls.sql
python3 scripts/test_authority_wait.py
echo "Complete synthetic migration chain and lifecycle preserved: $LAB"

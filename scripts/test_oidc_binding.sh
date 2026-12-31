#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
test -e "$ROOT/.git"
test -f "$ROOT/scripts/projectctl.py"
test -f "$ROOT/governance/PROJECT.json"
PG=/usr/lib/postgresql/18/bin
LAB=$(mktemp -d "$PWD/target/pg-oidc.XXXXXX")
chmod 700 "$LAB"; mkdir "$LAB/socket"
cleanup(){ if test -f "$LAB/data/postmaster.pid"; then "$PG/pg_ctl" -D "$LAB/data" -m fast -w stop; fi; }
trap cleanup EXIT
"$PG/initdb" -D "$LAB/data" --auth-local=peer --auth-host=reject --no-locale --encoding=UTF8 > "$LAB/initdb.log" 2>&1
u=$(id -un); [[ "$u" =~ ^[a-zA-Z0-9_-]+$ ]]
printf 'local all all peer map=dda_lab\nhost all all 0.0.0.0/0 reject\nhost all all ::0/0 reject\n' > "$LAB/data/pg_hba.conf"
for role in "$u" lab_fin_a lab_fin_b lab_audit_a lab_oidc_broker; do printf 'dda_lab %s %s\n' "$u" "$role"; done > "$LAB/data/pg_ident.conf"
"$PG/pg_ctl" -D "$LAB/data" -l "$LAB/postgres.log" -o "-k $LAB/socket -h '' -p 55484" -w start
export PGHOST="$LAB/socket" PGPORT=55484 PGDATABASE=postgres
for f in database/migrations/0001_ledger.sql database/tests/ledger.sql database/migrations/0002_restricted_ledger.sql database/tests/restricted_ledger.sql database/migrations/0003_compliance_review.sql database/migrations/0004_oidc_session_binding.sql database/migrations/0016_login_wait.sql database/tests/oidc_binding_fixture.sql; do "$PG/psql" -X -At -v ON_ERROR_STOP=1 -f "$f"; done
export DDA_LAB_SOCKET="$LAB/socket"
cargo test --locked --offline --test oidc_session_binding -- --ignored --nocapture
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "SELECT count(*)=1 FROM identity.login_attempt WHERE consumed_at IS NOT NULL"
python3 scripts/test_login_wait.py
echo "Isolated synthetic laboratory preserved: $LAB"

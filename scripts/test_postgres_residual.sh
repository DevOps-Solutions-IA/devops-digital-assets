#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
test -e "$ROOT/.git"
test -f "$ROOT/scripts/projectctl.py"
test -f "$ROOT/governance/PROJECT.json"
PG=/usr/lib/postgresql/18/bin
LAB=$(mktemp -d "$PWD/target/pg-residual.XXXXXX")
chmod 700 "$LAB"; mkdir "$LAB/socket"
cleanup(){ if test -f "$LAB/data/postmaster.pid"; then "$PG/pg_ctl" -D "$LAB/data" -m fast -w stop; fi; }
trap cleanup EXIT
"$PG/initdb" -D "$LAB/data" --auth-local=peer --auth-host=reject --no-locale --encoding=UTF8 > "$LAB/initdb.log" 2>&1
"$PG/pg_ctl" -D "$LAB/data" -l "$LAB/postgres.log" -o "-k $LAB/socket -h '' -p 55482" -w start
export PGHOST="$LAB/socket" PGPORT=55482 PGDATABASE=postgres
psql_cmd(){ "$PG/psql" -X -At -v ON_ERROR_STOP=1 "$@"; }
psql_cmd -c 'select version()'
psql_cmd -f database/migrations/0001_ledger.sql
psql_cmd -f database/tests/ledger.sql
psql_cmd -f database/migrations/0002_restricted_ledger.sql
psql_cmd -f database/tests/restricted_ledger.sql
snapshot(){ psql_cmd -d "$1" -c "SELECT jsonb_build_object('journal',(SELECT jsonb_agg(to_jsonb(j) ORDER BY journal_id) FROM ledger.journal j),'posting',(SELECT jsonb_agg(to_jsonb(p) ORDER BY tenant_id,journal_id,line_no) FROM ledger.posting p),'outbox',(SELECT jsonb_agg(to_jsonb(e) ORDER BY event_id) FROM ledger.outbox e),'receipt',(SELECT jsonb_agg(to_jsonb(r) ORDER BY tenant_id,event_id) FROM ledger.delivery_receipt r),'members',(SELECT jsonb_agg(to_jsonb(m) ORDER BY tenant_id,subject) FROM identity.membership m),'sessions',(SELECT jsonb_agg(to_jsonb(s) ORDER BY session_id) FROM identity.auth_session s))"; }
snapshot postgres > "$LAB/before.json"
start=$(date +%s%N)
"$PG/pg_dump" -Fc -f "$LAB/backup.dump" postgres
"$PG/createdb" dda_restore
"$PG/pg_restore" --exit-on-error -d dda_restore "$LAB/backup.dump"
snapshot dda_restore > "$LAB/restored.json"
cmp "$LAB/before.json" "$LAB/restored.json"
psql_cmd -d dda_restore -c "SET SESSION AUTHORIZATION lab_audit_a; SELECT count(*) FROM ledger.read_journals('00000000-0000-0000-0000-000000000003',0,100); RESET SESSION AUTHORIZATION;"
test "$(psql_cmd -d dda_restore -c "SELECT count(*) FROM ledger.journal")" = 4
printf 'PASS: logical restore exact snapshot and restored scoped read; elapsed_ms=%s\n' "$(( ($(date +%s%N)-start)/1000000 ))"
sha256sum "$LAB/backup.dump" "$LAB/before.json" "$LAB/restored.json"
echo "Synthetic lab preserved: $LAB"

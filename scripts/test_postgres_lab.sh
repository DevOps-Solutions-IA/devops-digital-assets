#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
test -e "$ROOT/.git"
test -f "$ROOT/scripts/projectctl.py"
test -f "$ROOT/governance/PROJECT.json"
PG=/usr/lib/postgresql/18/bin
LAB=$(mktemp -d "$ROOT/target/pg-f01.XXXXXX")
chmod 700 "$LAB"
mkdir "$LAB/socket"
cleanup(){ if test -f "$LAB/data/postmaster.pid"; then "$PG/pg_ctl" -D "$LAB/data" -m fast -w stop; fi; }
trap cleanup EXIT
"$PG/initdb" -D "$LAB/data" --auth-local=peer --auth-host=reject --no-locale --encoding=UTF8 > "$LAB/initdb.log" 2>&1
"$PG/pg_ctl" -D "$LAB/data" -l "$LAB/postgres.log" -o "-k $LAB/socket -h '' -p 55481" -w start
export PGHOST="$LAB/socket" PGPORT=55481 PGDATABASE=postgres
"$PG/psql" -X -v ON_ERROR_STOP=1 -Atc 'select version()'
"$PG/psql" -X -v ON_ERROR_STOP=1 -f database/migrations/0001_ledger.sql
"$PG/psql" -X -v ON_ERROR_STOP=1 -f database/tests/ledger.sql
# Concurrent exact replays on independent sessions.
SQL="select ledger.post('a','race','[{\"account\":\"fee_receivable\",\"asset\":\"USD\",\"side\":\"D\",\"units\":\"1\"},{\"account\":\"fee_revenue\",\"asset\":\"USD\",\"side\":\"C\",\"units\":\"1\"}]');"
pids=()
for i in $(seq 1 8); do "$PG/psql" -X -v ON_ERROR_STOP=1 -Atc "$SQL" > "$LAB/race-$i.txt" & pids+=("$!"); done
for p in "${pids[@]}"; do wait "$p"; done
test "$(sort -u "$LAB"/race-*.txt | wc -l)" -eq 1
test "$("$PG/psql" -X -Atc "select count(*) from ledger.journal where tenant_id='a' and idempotency_key='race'")" = 1
test "$("$PG/psql" -X -Atc 'select count(*) from ledger.outbox')" = 4
echo 'PASS: 8 concurrent replays; one journal and outbox'
echo "Isolated lab preserved: $LAB"

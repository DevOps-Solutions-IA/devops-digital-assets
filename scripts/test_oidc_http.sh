#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
test "$PWD" = /home/wundah/devops-digital-assets
PG=/usr/lib/postgresql/18/bin
LAB=$(mktemp -d "$PWD/target/pg-oidc-http.XXXXXX")
chmod 700 "$LAB"; mkdir "$LAB/socket"
cleanup(){ if test -n "${ISSUER_PID:-}"; then kill "$ISSUER_PID" 2>/dev/null || true; wait "$ISSUER_PID" 2>/dev/null || true; fi; if test -f "$LAB/data/postmaster.pid"; then "$PG/pg_ctl" -D "$LAB/data" -m fast -w stop; fi; }
trap cleanup EXIT
"$PG/initdb" -D "$LAB/data" --auth-local=peer --auth-host=reject --no-locale --encoding=UTF8 > "$LAB/initdb.log" 2>&1
u=$(id -un); [[ "$u" =~ ^[a-zA-Z0-9_-]+$ ]]
printf 'local all all peer map=dda_lab\nhost all all 0.0.0.0/0 reject\nhost all all ::0/0 reject\n' > "$LAB/data/pg_hba.conf"
for role in "$u" lab_fin_a lab_fin_b lab_audit_a lab_oidc_broker; do printf 'dda_lab %s %s\n' "$u" "$role"; done > "$LAB/data/pg_ident.conf"
"$PG/pg_ctl" -D "$LAB/data" -l "$LAB/postgres.log" -o "-k $LAB/socket -h '' -p 55488" -w start
export PGHOST="$LAB/socket" PGPORT=55488 PGDATABASE=postgres
for f in database/migrations/0001_ledger.sql database/tests/ledger.sql database/migrations/0002_restricted_ledger.sql database/tests/restricted_ledger.sql database/migrations/0003_compliance_review.sql database/migrations/0004_oidc_session_binding.sql database/tests/oidc_binding_fixture.sql; do "$PG/psql" -X -At -v ON_ERROR_STOP=1 -f "$f"; done
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "INSERT INTO identity.oidc_binding(issuer,external_subject,tenant_id,subject,allow_mfa) VALUES ('http://127.0.0.1:55486','synthetic-subject','a','fa',false)"
node labs/oidc/issuer.mjs > "$LAB/issuer.log" 2>&1 & ISSUER_PID=$!
for i in $(seq 1 40); do if curl --noproxy '*' --silent --fail --max-time 1 http://127.0.0.1:55486/.well-known/openid-configuration >/dev/null; then break; fi; kill -0 "$ISSUER_PID"; sleep .1; done
export DDA_LAB_SOCKET="$LAB/socket"
cargo test --locked --offline --test oidc_http_flow -- --ignored --nocapture
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "SELECT count(*)=1 FROM identity.login_attempt WHERE consumed_at IS NOT NULL"
echo "Isolated synthetic laboratory preserved: $LAB"

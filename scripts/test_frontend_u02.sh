#!/usr/bin/env bash
set -euo pipefail
# F02 U02: real OIDC issuer, PKCE, Rust broker and PostgreSQL; no financial calls.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
test -e "$ROOT/.git"
test -f "$ROOT/scripts/projectctl.py"
test -f "$ROOT/governance/PROJECT.json"
PG=/usr/lib/postgresql/18/bin
TOOLS="$PWD/target/admission-f01-014/validator-venv/bin"
test -x "$TOOLS/python3"
export PATH="$TOOLS:$PATH"
umask 077
LAB=$(mktemp -d "$PWD/target/pg-frontend-u02.XXXXXX")
chmod 700 "$LAB"; mkdir "$LAB/socket"
cleanup(){ for pid in "${API_PID:-}" "${WEB_PID:-}" "${BFF_PID:-}" "${ISSUER_PID:-}"; do if test -n "$pid"; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; done; if test -f "$LAB/data/postmaster.pid"; then "$PG/pg_ctl" -D "$LAB/data" -m fast -w stop; fi; }
trap cleanup EXIT
"$PG/initdb" -D "$LAB/data" --auth-local=peer --auth-host=reject --no-locale --encoding=UTF8 > "$LAB/initdb.log" 2>&1
u=$(id -un); [[ "$u" =~ ^[a-zA-Z0-9_-]+$ ]]
printf 'local replication all peer map=dda_lab\nlocal all all peer map=dda_lab\nhost all all 0.0.0.0/0 reject\nhost all all ::0/0 reject\n' > "$LAB/data/pg_hba.conf"
for role in "$u" lab_observer lab_oidc_broker lab_web_runtime lab_api_resolver lab_bank_statement lab_provider_statement lab_fin_a lab_fin_b lab_source_a lab_quote_source lab_client_op lab_client_approver lab_client_other lab_review_a lab_wallet_verifier lab_bank_observer lab_settler lab_audit_a; do printf 'dda_lab %s %s\n' "$u" "$role"; done > "$LAB/data/pg_ident.conf"
"$PG/pg_ctl" -D "$LAB/data" -l "$LAB/postgres.log" -o "-k $LAB/socket -h '' -p 55493" -w start
export PGHOST="$LAB/socket" PGPORT=55493 PGDATABASE=postgres DDA_LAB_SOCKET="$LAB/socket" DDA_LAB_ADMIN="$u"
for f in database/migrations/0001_ledger.sql database/tests/ledger.sql database/migrations/0002_restricted_ledger.sql database/tests/restricted_ledger.sql database/migrations/0003_compliance_review.sql database/tests/compliance_review.sql database/migrations/0004_oidc_session_binding.sql database/migrations/0005_compliance_intent.sql database/tests/compliance_intent.sql database/migrations/0006_order_approval.sql database/tests/order_approval_fixture.sql database/migrations/0007_lab_funding_settlement.sql database/tests/settlement_fixture.sql database/migrations/0008_lab_lifecycle.sql database/migrations/0009_lab_policy_registry.sql database/migrations/0010_financial_audit.sql database/migrations/0011_financial_replay_documents.sql database/migrations/0012_local_controls.sql database/migrations/0013_statements.sql database/tests/statement_fixture.sql database/migrations/0014_statement_review.sql database/migrations/0015_refresh_authority.sql database/migrations/0016_login_wait.sql database/migrations/0017_adverse_statement.sql database/migrations/0018_institutional_api.sql database/tests/institutional_fixture.sql database/migrations/0019_observability.sql database/migrations/0020_web_session.sql; do "$PG/psql" -X -At -v ON_ERROR_STOP=1 -f "$f"; done

"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "CREATE ROLE lab_observer LOGIN IN ROLE dda_observer"
export DDA_API_SOCKET="$LAB/socket" DDA_API_PGPORT=55493 DDA_API_PORT=55492
export DDA_WEB_SOCKET="$LAB/socket" DDA_WEB_PGPORT=55493 DDA_PIN="$LAB/pin.json"
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "CREATE ROLE lab_web_runtime LOGIN IN ROLE dda_web_runtime; INSERT INTO identity.oidc_binding(issuer,external_subject,tenant_id,subject,allow_mfa) VALUES ('http://127.0.0.1:55486','synthetic-subject','b','fb',true);"
# Prove least-privilege at real PostgreSQL boundary.
"$PG/psql" -X -At -v ON_ERROR_STOP=1 <<'SQL'
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$ BEGIN
 BEGIN PERFORM 1 FROM identity.auth_session; RAISE EXCEPTION 'raw session read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM identity.web_session; RAISE EXCEPTION 'raw handle read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM identity.bind_web_session(repeat('a',43),'00000000-0000-0000-0000-000000000001'); RAISE EXCEPTION 'runtime may bind'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM ledger.journal; RAISE EXCEPTION 'runtime may read ledger'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SELECT 'PASS web runtime cannot read raw sessions/handles/ledger or bind sessions';
SQL
export DDA_PASSWORD=$(openssl rand -hex 32)
export DDA_SECOND=$(openssl rand -hex 32)
DDA_SECOND_PUBLIC=$(python3 -c 'import os,base64;from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey;from cryptography.hazmat.primitives.serialization import Encoding,PublicFormat;print(base64.b64encode(Ed25519PrivateKey.from_private_bytes(bytes.fromhex(os.environ["DDA_SECOND"])).public_key().public_bytes(Encoding.DER,PublicFormat.SubjectPublicKeyInfo)).decode())')
DDA_PASSWORD_HASH=$(printf %s "$DDA_PASSWORD" | sha256sum | cut -d' ' -f1)
env -i PATH="$PATH" DDA_PIN="$DDA_PIN" DDA_PASSWORD_HASH="$DDA_PASSWORD_HASH" DDA_SECOND_PUBLIC="$DDA_SECOND_PUBLIC" DDA_WEB_INTERACTION=1 node labs/oidc/issuer.mjs > "$LAB/issuer.log" 2>&1 & ISSUER_PID=$!
for i in $(seq 1 40); do if curl --noproxy '*' --silent --fail --max-time 1 http://127.0.0.1:55486/.well-known/openid-configuration >/dev/null; then break; fi; kill -0 "$ISSUER_PID"; sleep .1; done
test -f "$DDA_PIN"
env -i PATH="$PATH" DDA_WEB_SOCKET="$DDA_WEB_SOCKET" DDA_WEB_PGPORT="$DDA_WEB_PGPORT" DDA_PIN="$DDA_PIN" python3 scripts/frontend_identity_http.py > "$LAB/bff.log" 2>&1 & BFF_PID=$!
python3 - "$LAB/api-secrets.json" <<'PYKEY'
import json,os,secrets,sys
fd=os.open(sys.argv[1],os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
with os.fdopen(fd,'w') as f:json.dump({k:secrets.token_urlsafe(32) for k in ('rfq','bank','event')},f)
PYKEY
test -f "$PWD/target/release/institutional_api"
# Explicitly loopback: static Release build and narrow same-origin health proxy.
env -i PATH="$PATH" DDA_API_SOCKET="$DDA_API_SOCKET" DDA_API_PGPORT="$DDA_API_PGPORT" DDA_API_PORT="$DDA_API_PORT" python3 scripts/institutional_http.py > "$LAB/api.log" 2>&1 & API_PID=$!
(cd apps/enterprise-web && exec node node_modules/vite/bin/vite.js preview --host 127.0.0.1 --port 55502 --strictPort) > "$LAB/frontend.log" 2>&1 & WEB_PID=$!
for i in $(seq 1 50); do
 if curl --noproxy '*' --silent --fail --max-time 2 http://127.0.0.1:55502/v1/health >/dev/null; then break; fi
 kill -0 "$API_PID" "$WEB_PID"; sleep .1
done
curl --noproxy '*' --silent --fail http://127.0.0.1:55502/v1/health
echo
cd apps/enterprise-web
# Auth tests have private synthetic credentials: no traces/screenshots of login credentials.
npx --no-install playwright test tests/identity.spec.ts --grep-invert 'database outage fails' --trace off > "$LAB/browser-private.log" 2>&1 || { grep -E 'tests/identity.spec.ts:[0-9]+:[0-9]+|failed|passed|Timeout|Error:' "$LAB/browser-private.log" | sed -E 's/[A-Za-z0-9_-]{43,}/[REDACTED]/g' | head -60; exit 1; }
grep -E 'Running [0-9]+ tests|tests/identity.spec.ts:[0-9]+:[0-9]+|[0-9]+ passed' "$LAB/browser-private.log"
npm run test:e2e
# Assert actual sessions were created and web handles are hashed, with revocation.
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "SELECT count(*)>=4 AND bool_and(octet_length(handle_hash)=32) FROM identity.web_session" | grep -qx t
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "SELECT count(*)>=2 FROM identity.web_session w JOIN identity.auth_session s USING(session_id) WHERE revoked_at IS NOT NULL" | grep -qx t
echo "PASS real sessions persisted as hashed handles and revoked via underlying PostgreSQL"
export DDA_U02_DATA="$LAB/data"
npx --no-install playwright test tests/identity.spec.ts --grep 'database outage fails' --trace off > "$LAB/outage-private.log" 2>&1 || { grep -E 'tests/identity.spec.ts:[0-9]+:[0-9]+|failed|passed|Timeout|Error:' "$LAB/outage-private.log" | sed -E 's/[A-Za-z0-9_-]{43,}/[REDACTED]/g' | head -60; exit 1; }
grep -E 'Running [0-9]+ test|tests/identity.spec.ts:[0-9]+:[0-9]+|[0-9]+ passed' "$LAB/outage-private.log"
echo "U02 isolated evidence preserved: $LAB"

#!/usr/bin/env bash
set -euo pipefail
# U03E integrated laboratory: authentic settlement documents plus portal quotes, wallets, native control.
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
df -h "$ROOT" | tail -1
LAB=$(mktemp -d "$PWD/target/pg-portal-u03e.XXXXXX")
chmod 700 "$LAB"; mkdir "$LAB/socket"
cleanup(){ for pid in "${API_PID:-}" "${WEB_PID:-}" "${BFF_PID:-}" "${ISSUER_PID:-}"; do if test -n "$pid"; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; done; if test -f "$LAB/data/postmaster.pid"; then "$PG/pg_ctl" -D "$LAB/data" -m fast -w stop; fi; }
trap cleanup EXIT
"$PG/initdb" -D "$LAB/data" --auth-local=peer --auth-host=reject --no-locale --encoding=UTF8 > "$LAB/initdb.log" 2>&1
u=$(id -un); [[ "$u" =~ ^[a-zA-Z0-9_-]+$ ]]
printf 'local replication all peer map=dda_lab\nlocal all all peer map=dda_lab\nhost all all 0.0.0.0/0 reject\nhost all all ::0/0 reject\n' > "$LAB/data/pg_hba.conf"
for role in "$u" lab_observer lab_portal_wallet_registration_reviewer lab_portal_wallet_verifier lab_portal_quote_resolver lab_portal_c_approver lab_oidc_broker lab_web_runtime lab_api_resolver lab_bank_statement lab_provider_statement lab_fin_a lab_fin_b lab_source_a lab_quote_source lab_client_op lab_client_approver lab_client_other lab_review_a lab_wallet_verifier lab_bank_observer lab_settler lab_audit_a; do printf 'dda_lab %s %s\n' "$u" "$role"; done > "$LAB/data/pg_ident.conf"
"$PG/pg_ctl" -D "$LAB/data" -l "$LAB/postgres.log" -o "-k $LAB/socket -h '' -p 55490" -w start
export PGHOST="$LAB/socket" PGPORT=55490 PGDATABASE=postgres DDA_LAB_SOCKET="$LAB/socket" DDA_LAB_ADMIN="$u"
for f in database/migrations/0001_ledger.sql database/tests/ledger.sql database/migrations/0002_restricted_ledger.sql database/tests/restricted_ledger.sql database/migrations/0003_compliance_review.sql database/tests/compliance_review.sql database/migrations/0004_oidc_session_binding.sql database/migrations/0005_compliance_intent.sql database/tests/compliance_intent.sql database/migrations/0006_order_approval.sql database/tests/order_approval_fixture.sql database/migrations/0007_lab_funding_settlement.sql database/tests/settlement_fixture.sql database/migrations/0008_lab_lifecycle.sql database/migrations/0009_lab_policy_registry.sql database/migrations/0010_financial_audit.sql database/migrations/0011_financial_replay_documents.sql database/migrations/0012_local_controls.sql database/migrations/0013_statements.sql database/tests/statement_fixture.sql database/migrations/0014_statement_review.sql database/migrations/0015_refresh_authority.sql database/migrations/0016_login_wait.sql database/migrations/0017_adverse_statement.sql; do "$PG/psql" -X -At -v ON_ERROR_STOP=1 -f "$f"; done
CARGO_HOME="$PWD/target/admission-f01-003/cargo-home" cargo test --locked --offline --test settlement_flow -- --ignored --nocapture
CARGO_HOME="$PWD/target/admission-f01-003/cargo-home" cargo test --locked --offline --test lifecycle_integrated -- --ignored --nocapture
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/financial_controls.sql
for f in database/migrations/0018_institutional_api.sql database/tests/portal_u03d_institutional.sql database/migrations/0019_observability.sql database/migrations/0020_web_session.sql; do "$PG/psql" -X -At -v ON_ERROR_STOP=1 -f "$f"; done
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
# settlement_flow revokes lab-wallet as authentic lifecycle evidence; quoting needs a later unrevoked laboratory wallet.
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "INSERT INTO settlement.wallet VALUES('a','u03e-wallet','USDT_TRON',decode('3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c','hex'))"
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "UPDATE identity.auth_session SET mfa_verified_at=clock_timestamp() WHERE session_id IN ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000013');"
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/portal_u03d_assert.sql
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -f database/tests/portal_u03e_assert.sql
echo "PASS U03E PostgreSQL authentic documents plus portal fixtures"
echo "Isolated laboratory retained: $LAB"

if [ "${1:-}" != "--http" ] && [ "${1:-}" != "--browser" ]; then exit 0; fi
"$PG/psql" -X -At -v ON_ERROR_STOP=1 -c "CREATE ROLE lab_observer LOGIN IN ROLE dda_observer"
export DDA_API_SOCKET="$LAB/socket" DDA_API_PGPORT=55490 DDA_API_PORT=55492
export DDA_WEB_SOCKET="$LAB/socket" DDA_WEB_PGPORT=55490 DDA_PIN="$LAB/pin.json"
export DDA_PASSWORD=$(openssl rand -hex 32)
export DDA_SECOND=$(openssl rand -hex 32)
export DDA_U03B_APPROVER_PASSWORD=$(openssl rand -hex 32)
export DDA_U03B_APPROVER_SECOND=$(openssl rand -hex 32)
export DDA_U03C_REVIEWER_PASSWORD=$(openssl rand -hex 32)
export DDA_U03C_REVIEWER_SECOND=$(openssl rand -hex 32)
DDA_U03B_APPROVER_HASH=$(printf %s "$DDA_U03B_APPROVER_PASSWORD" | sha256sum | cut -d' ' -f1)
DDA_U03B_APPROVER_PUBLIC=$(python3 -c 'import os,base64;from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey;from cryptography.hazmat.primitives.serialization import Encoding,PublicFormat;print(base64.b64encode(Ed25519PrivateKey.from_private_bytes(bytes.fromhex(os.environ["DDA_U03B_APPROVER_SECOND"])).public_key().public_bytes(Encoding.DER,PublicFormat.SubjectPublicKeyInfo)).decode())')
DDA_U03C_REVIEWER_HASH=$(printf %s "$DDA_U03C_REVIEWER_PASSWORD" | sha256sum | cut -d' ' -f1)
DDA_U03C_REVIEWER_PUBLIC=$(python3 -c 'import os,base64;from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey;from cryptography.hazmat.primitives.serialization import Encoding,PublicFormat;print(base64.b64encode(Ed25519PrivateKey.from_private_bytes(bytes.fromhex(os.environ["DDA_U03C_REVIEWER_SECOND"])).public_key().public_bytes(Encoding.DER,PublicFormat.SubjectPublicKeyInfo)).decode())')
DDA_SECOND_PUBLIC=$(python3 -c 'import os,base64;from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey;from cryptography.hazmat.primitives.serialization import Encoding,PublicFormat;print(base64.b64encode(Ed25519PrivateKey.from_private_bytes(bytes.fromhex(os.environ["DDA_SECOND"])).public_key().public_bytes(Encoding.DER,PublicFormat.SubjectPublicKeyInfo)).decode())')
DDA_PASSWORD_HASH=$(printf %s "$DDA_PASSWORD" | sha256sum | cut -d' ' -f1)
env -i PATH="$PATH" DDA_PIN="$DDA_PIN" DDA_PASSWORD_HASH="$DDA_PASSWORD_HASH" DDA_SECOND_PUBLIC="$DDA_SECOND_PUBLIC" DDA_WEB_INTERACTION=1 DDA_U03B_APPROVER_HASH="$DDA_U03B_APPROVER_HASH" DDA_U03B_APPROVER_PUBLIC="$DDA_U03B_APPROVER_PUBLIC" DDA_U03C_REVIEWER_HASH="$DDA_U03C_REVIEWER_HASH" DDA_U03C_REVIEWER_PUBLIC="$DDA_U03C_REVIEWER_PUBLIC" node labs/oidc/issuer.mjs > "$LAB/issuer.log" 2>&1 & ISSUER_PID=$!
for i in $(seq 1 40); do if curl --noproxy '*' --silent --fail --max-time 1 http://127.0.0.1:55486/.well-known/openid-configuration >/dev/null; then break; fi; kill -0 "$ISSUER_PID"; sleep .1; done
test -f "$DDA_PIN"
test -f "$PWD/target/release/frontend_identity"
test -f "$PWD/target/release/institutional_api"
test -f "$PWD/target/release/portal_quote"
test -f "$PWD/target/release/portal_wallet"
env -i PATH="$PATH" DDA_WEB_SOCKET="$DDA_WEB_SOCKET" DDA_WEB_PGPORT="$DDA_WEB_PGPORT" DDA_PIN="$DDA_PIN" python3 scripts/frontend_identity_http.py > "$LAB/bff.log" 2>&1 & BFF_PID=$!
python3 - "$LAB/api-secrets.json" <<'PYKEY'
import json,os,secrets,sys
fd=os.open(sys.argv[1],os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
with os.fdopen(fd,'w') as f:json.dump({k:secrets.token_urlsafe(32) for k in ('rfq','bank','event')},f)
PYKEY
env -i PATH="$PATH" DDA_API_SOCKET="$DDA_API_SOCKET" DDA_API_PGPORT="$DDA_API_PGPORT" DDA_API_PORT="$DDA_API_PORT" python3 scripts/institutional_http.py > "$LAB/api.log" 2>&1 & API_PID=$!
(cd apps/enterprise-web && exec node node_modules/vite/bin/vite.js preview --host 127.0.0.1 --port 55502 --strictPort) > "$LAB/frontend.log" 2>&1 & WEB_PID=$!
for i in $(seq 1 50); do
 if curl --noproxy '*' --silent --fail --max-time 2 http://127.0.0.1:55502/v1/health >/dev/null; then break; fi
 kill -0 "$API_PID" "$WEB_PID"; sleep .1
done
curl --noproxy '*' --silent --fail http://127.0.0.1:55502/v1/health
echo
python3 scripts/check_portal_contracts.py
python3 scripts/test_portal_u03e_http.py
echo "PASS U03E actual BFF HTTP over integrated laboratory"
if [ "${1:-}" != "--browser" ]; then exit 0; fi
export DDA_U03E_DATA="$LAB/data"
cd apps/enterprise-web
npx --no-install playwright test tests/portal-u03e.spec.ts --trace off > "$LAB/browser-private.log" 2>&1 || { grep -E 'tests/portal-u03e.spec.ts:[0-9]+:[0-9]+|failed|passed|Timeout|Error:' "$LAB/browser-private.log" | sed -E 's/[A-Za-z0-9_-]{43,}/[REDACTED]/g' | head -80; exit 1; }
grep -E 'Running [0-9]+ tests|tests/portal-u03e.spec.ts:[0-9]+:[0-9]+|[0-9]+ passed' "$LAB/browser-private.log"
echo "PASS U03E Chromium integrated portal; wallet app, account chain-state and physical key remain OPEN"

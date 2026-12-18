"""Deterministic login expiry while waiting on the row lock, isolated local PostgreSQL."""
import os
from pathlib import Path
import subprocess
import time

host = Path(os.environ["PGHOST"]).resolve()
if not host.is_relative_to(Path.cwd() / "target") or host.name != "socket" or not __debug__:
    raise RuntimeError("isolated test socket and assertions required")
psql = ["/usr/lib/postgresql/18/bin/psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1"]
def sql(query, role=None):
    cmd = psql + (["-U", role] if role else [])
    return subprocess.check_output(cmd + ["-c", query], text=True, timeout=6).strip()

state, nonce = "r" * 43, "n" * 43
broker = "lab_oidc_broker"
issuer = "https://issuer.local.invalid"
sql(f"SELECT identity.begin_login('{state}','{nonce}','a','{issuer}')",broker)
with subprocess.Popen(psql, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as holder:
    try:
        print(f"BEGIN; SELECT 'locked' FROM identity.login_attempt WHERE state_hash=sha256(convert_to('{state}','UTF8')) FOR UPDATE;",file=holder.stdin,flush=True)
        assert holder.stdout.readline().strip() == "locked"
        issued = int(sql("SELECT floor(extract(epoch FROM clock_timestamp()))::bigint"))
        query = f"SELECT identity.consume_login('{state}','{nonce}','{issuer}','synthetic-subject',{issued},{issued+3},{issued})"
        with subprocess.Popen(psql+["-U",broker,"-v","VERBOSITY=verbose","-c",query],
            env={**os.environ,"PGAPPNAME":"login-expiry-race","PGOPTIONS":"-c statement_timeout=8000"},
            stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True) as worker:
            for _ in range(60):
                if sql("SELECT count(*) FROM pg_stat_activity WHERE application_name='login-expiry-race' AND wait_event_type='Lock'") == "1":
                    break
                time.sleep(.02)
            else:
                raise RuntimeError("row wait not observed")
            sql(f"SELECT pg_sleep(greatest(0,{issued+3}-extract(epoch FROM clock_timestamp()))+0.1)")
            print("COMMIT;",file=holder.stdin,flush=True)
            _, err = worker.communicate(timeout=8)
            unconsumed = sql(f"SELECT consumed_at IS NULL FROM identity.login_attempt WHERE state_hash=sha256(convert_to('{state}','UTF8'))")
            assert worker.returncode != 0 and "42501" in err and unconsumed == "t"
            print("PASS expired identity during row wait rejected; login attempt unconsumed")
    finally:
        holder.stdin.close()

"""Full-chain isolated PG regression: identity binding and compliance source races."""
import os
from pathlib import Path
import subprocess
import time

host = Path(os.environ["PGHOST"]).resolve()
if not host.is_relative_to(Path.cwd() / "target") or host.name != "socket" or not __debug__:
    raise RuntimeError("isolated test socket and assertions required")
psql = ["/usr/lib/postgresql/18/bin/psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1"]
def sql(query, role=None):
    return subprocess.check_output(psql+(["-U",role] if role else [])+["-c",query],text=True,timeout=8).strip()

def race(label, hold, query, role, during, inspect):
    with subprocess.Popen(psql,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as holder:
        try:
            print(f"BEGIN; {hold}; SELECT 'locked';",file=holder.stdin,flush=True)
            while holder.stdout.readline().strip() != "locked":
                if holder.poll() is not None:
                    raise RuntimeError("lock holder exited")
            with subprocess.Popen(psql+["-U",role,"-v","VERBOSITY=verbose","-c",query],
                env={**os.environ,"PGAPPNAME":label,"PGOPTIONS":"-c statement_timeout=10000"},
                stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True) as worker:
                for _ in range(100):
                    if sql(f"SELECT count(*) FROM pg_stat_activity WHERE application_name='{label}' AND wait_event_type='Lock'")=="1":
                        break
                    time.sleep(.02)
                else:
                    raise RuntimeError("wait not observed: "+label)
                print(during,file=holder.stdin,flush=True)
                print("COMMIT;",file=holder.stdin,flush=True)
                _,err=worker.communicate(timeout=12)
                value=sql(inspect)
                print(label,"wait observed, result",value,"exit",worker.returncode,flush=True)
                return worker.returncode,err,value
        finally:
            holder.stdin.close()

sql("""CREATE ROLE lab_oidc_broker LOGIN IN ROLE dda_identity_broker;
INSERT INTO identity.membership VALUES('a','login-race','FINANCE_OPERATOR',true);
INSERT INTO identity.oidc_binding VALUES('https://issuer.local.invalid','race-subject','a','login-race',true,true)""")
state,nonce="x"*43,"y"*43
sql(f"SELECT identity.begin_login('{state}','{nonce}','a','https://issuer.local.invalid')","lab_oidc_broker")
issued=int(sql("SELECT floor(extract(epoch FROM clock_timestamp()))::bigint"))
before=race("binding-disable","LOCK identity.auth_session IN SHARE MODE; SELECT 1 FROM identity.oidc_binding WHERE external_subject='race-subject' FOR UPDATE",
    f"SELECT identity.consume_login('{state}','{nonce}','https://issuer.local.invalid','race-subject',{issued},{issued+60},{issued})",
    "lab_oidc_broker","UPDATE identity.oidc_binding SET active=false WHERE external_subject='race-subject';",
    "SELECT count(*) FROM identity.auth_session WHERE subject='login-race' AND revoked_at IS NULL")
checks='{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}'
def screening(mode):
    label="source-"+mode
    duration="2 seconds" if mode=="expiry" else "60 seconds"
    # Both observations use the same fixed timestamp, not a moving expression.
    query=f"""SELECT compliance.record_synthetic('{label}','{checks}','USD','1',clock_timestamp()-interval '1 second',clock_timestamp()+interval '{duration}')"""
    during="SELECT pg_sleep(2.5);" if mode=="expiry" else "UPDATE compliance.source_principal SET active=false WHERE login_name='lab_source_a';"
    return race(label,f"SELECT pg_advisory_xact_lock(hashtextextended('compliance:a'||chr(31)||'{label}',0))",
        query,"lab_source_a",during,
        f"SELECT coalesce(string_agg(verdict,','),'NONE') FROM compliance.assessment WHERE case_ref='{label}'")
expiry=screening("expiry")
revoked=screening("revoked")
assert before[0]!=0 and "42501" in before[1] and before[2]=="0"
assert expiry[0]==0 and expiry[2]=="UNKNOWN"
assert revoked[0]!=0 and "42501" in revoked[1] and revoked[2]=="NONE"
print("PASS binding revocation, expired screening and revoked source after observed lock waits")

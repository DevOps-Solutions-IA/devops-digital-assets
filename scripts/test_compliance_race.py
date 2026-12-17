"""Two real PostgreSQL sessions; verify source update serializes before admission."""
import os,subprocess,time
PG="/usr/lib/postgresql/18/bin/psql"
def query(sql):
    return subprocess.check_output([PG,"-X","-At","-v","ON_ERROR_STOP=1","-c",sql],text=True).strip()
def wait_until(sql,proc,seconds=4):
    deadline=time.monotonic()+seconds
    while time.monotonic()<deadline:
        if proc.poll() is not None: raise RuntimeError("session terminated unexpectedly")
        if query(sql)=="t": return
        time.sleep(.05)
    raise RuntimeError("expected PostgreSQL state not observed")
source_sql="""BEGIN;
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('race-case','{"organization":"CLEAR","beneficiaries":"UNKNOWN","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','1000',clock_timestamp(),clock_timestamp()+interval '1 hour');
SELECT pg_sleep(5);
COMMIT;"""
source=subprocess.Popen([PG,"-X","-At","-v","ON_ERROR_STOP=1","-c",source_sql],env={**os.environ,"PGAPPNAME":"dda_source_race"},stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
intent=None
try:
    wait_until("SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='dda_source_race' AND wait_event='PgSleep')",source)
    intent_sql="SET SESSION AUTHORIZATION lab_fin_a; SELECT orders.admit_lab_intent('00000000-0000-0000-0000-000000000001','q-race','race-key');"
    intent=subprocess.Popen([PG,"-X","-At","-v","ON_ERROR_STOP=1","-c",intent_sql],env={**os.environ,"PGAPPNAME":"dda_intent_race"},stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    wait_until("SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='dda_intent_race' AND wait_event_type='Lock' AND wait_event='advisory')",intent)
    so,se=source.communicate(timeout=10)
    assert source.returncode==0,se
    io,ie=intent.communicate(timeout=10)
    assert intent.returncode!=0 and "laboratory admission denied" in ie,ie
    assert query("SELECT count(*)=0 FROM orders.lab_intent WHERE quote_id='q-race'")=="t"
    print("PASS: actual concurrent source transaction holds case lock; waiting intent denied after UNKNOWN commits; zero intent")
finally:
    for p in (source,intent):
        if p is not None and p.poll() is None:
            p.terminate();p.communicate(timeout=5)

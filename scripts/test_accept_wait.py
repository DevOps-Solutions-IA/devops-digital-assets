"""Two real PostgreSQL connections in the disposable order lab only."""
import os
from pathlib import Path
import subprocess
import time

host = Path(os.environ['PGHOST']).resolve()
if not host.is_relative_to(Path.cwd()/'target') or host.name != 'socket' or not __debug__:
    raise RuntimeError('isolated test socket and assertions required')
psql = ['/usr/lib/postgresql/18/bin/psql','-X','-qAt','-v','ON_ERROR_STOP=1']
def sql(query):
    return subprocess.check_output(psql+['-c',query],text=True,timeout=6).strip()

def check(mode):
    name = 'race-'+mode
    expiry = '2 seconds' if mode=='expiry' else '60 seconds'
    sql(f"""
    INSERT INTO orders.lab_quote VALUES('a','{name}','order-case','USD',100,clock_timestamp()+interval '{expiry}');
    INSERT INTO orders.quote_terms VALUES('a','{name}','lab-wallet','USDT_TRON',1000,2,102,160,1,repeat('f',64));
    """)
    with subprocess.Popen(psql,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as holder:
        try:
            print(f"BEGIN; SELECT pg_advisory_xact_lock(hashtextextended('accept:a'||chr(31)||'{name}',0)); SELECT 'locked';",file=holder.stdin,flush=True)
            assert holder.stdout.readline().strip()==''
            assert holder.stdout.readline().strip()=='locked'
            query=f"SELECT orders.accept_quote('00000000-0000-0000-0000-000000000011','{name}',repeat('f',64))"
            with subprocess.Popen(psql+['-U','lab_client_op','-v','VERBOSITY=verbose','-c',query],
                    env={**os.environ,'PGAPPNAME':name,'PGOPTIONS':'-c statement_timeout=6000'},
                    stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True) as worker:
                for _ in range(60):
                    if sql(f"SELECT count(*) FROM pg_stat_activity WHERE application_name='{name}' AND wait_event='advisory'")=='1':
                        break
                    time.sleep(.02)
                else: raise RuntimeError('wait not observed')
                if mode=='expiry':
                    sql(f"SELECT pg_sleep(greatest(0,extract(epoch FROM expires_at-clock_timestamp()))+0.1) FROM orders.lab_quote WHERE quote_id='{name}'")
                else:
                    sql("UPDATE identity.auth_session SET revoked_at=clock_timestamp() WHERE session_id='00000000-0000-0000-0000-000000000011'")
                print('COMMIT;',file=holder.stdin,flush=True)
                _,err=worker.communicate(timeout=8)
                rows=sql(f"SELECT count(*) FROM orders.client_acceptance WHERE quote_id='{name}'")
                ok=worker.returncode!=0 and '42501' in err and rows=='0'
                print(mode,'wait observed, acceptance rows',rows,'PASS' if ok else 'FAIL',flush=True)
                return ok
        finally:
            holder.stdin.close()
if not all([check('expiry'),check('revocation')]):
    raise SystemExit(1)

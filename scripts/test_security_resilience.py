"""B18 isolated physical PostgreSQL backup, verified restore, crash and access controls."""
from concurrent.futures import ThreadPoolExecutor
import base64
import hashlib
import http.client
import json
import os
from pathlib import Path
import shutil
import secrets
import sys
import socket
import subprocess
import time

ROOT=Path(__file__).resolve().parents[1]
PG=Path("/usr/lib/postgresql/18/bin")
source=Path(os.environ["DDA_API_SOCKET"]).resolve()
lab=source.parent
source_port=int(os.environ["DDA_API_PGPORT"])
api_port=int(os.environ["DDA_API_PORT"])
admin=os.environ["DDA_LAB_ADMIN"]
assert lab.is_relative_to(ROOT/"target") and source.name=="socket" and lab.name.startswith("pg-institutional-api.")
assert source_port==55493 and api_port==55492 and lab.stat().st_mode&0o777==0o700
restore=lab/"recovery"
restore.mkdir(mode=0o700)
restored_socket=restore/"socket"
restored_socket.mkdir(mode=0o700)
restored_port=55494
backup=lab/"physical-backup"
data=restore/"data"
secret=lab/"api-secrets.json"
def run(args,timeout=45,fail=False,env=None):
    r=subprocess.run([str(x) for x in args],capture_output=True,timeout=timeout,env=env)
    if fail:
        assert r.returncode!=0,"negative unexpectedly accepted"
        return r
    if r.returncode:
        # Private full raw command output remains in the isolated lab, not evidence.
        with (lab/"security-command-failure.log").open("ab") as f:f.write(r.stderr)
        raise RuntimeError("command failed: "+Path(str(args[0])).name+" exit "+str(r.returncode))
    return r
def pg_cmd(program,path,port,role=admin):
    return [PG/program,"-h",path,"-p",str(port),"-U",role,"-w"]
def sql(q,path=source,port=source_port,role=admin,fail=False):
    return run(pg_cmd("psql",path,port,role)+["-X","-qAt","-v","ON_ERROR_STOP=1","-d","postgres","-c",q],fail=fail).stdout.decode().strip()
def req(path,method="GET",payload=None):
    c=http.client.HTTPConnection("127.0.0.1",api_port,timeout=10)
    try:
        c.request(method,path,body=json.dumps(payload) if payload is not None else None,headers={"Content-Type":"application/json"} if payload is not None else {})
        r=c.getresponse();return r.status,json.loads(r.read())
    finally:c.close()
# Secret negative tests: chmod, missing, symlink, duplicated roles, malformed, rotation.
original=secret.read_bytes()
assert req("/v1/health")[0]==200
shadow=lab/"api-secrets-preserved.json"
assert not shadow.exists()
secret.rename(shadow)
try:
    assert req("/v1/live")[0]==200 and req("/v1/health")[0]==503
    secret.symlink_to(shadow.name)
    assert req("/v1/health")[0]==503
    secret.unlink()
    os.link(shadow,secret)
    assert req("/v1/health")[0]==503
    secret.unlink()
    # Temporary synthetic invalid inputs, never printed.
    same=secrets.token_urlsafe(32)
    zero=base64.urlsafe_b64encode(bytes(32)).decode().rstrip("=")
    for payload,mode in [(original,0o644),(b"{}",0o600),(b'{"rfq":"x","rfq":"y","bank":"x","event":"x"}',0o600),
                         (json.dumps(dict(rfq=same,bank=same,event=same)).encode(),0o600),
                         (json.dumps(dict(rfq=zero,bank=secrets.token_urlsafe(32),event=secrets.token_urlsafe(32))).encode(),0o600)]:
        fd=os.open(secret,os.O_WRONLY|os.O_CREAT|os.O_EXCL,mode)
        with os.fdopen(fd,"wb") as f:f.write(payload)
        os.chmod(secret,mode)
        assert req("/v1/health")[0]==503
        # Preserve each test input under the private lab, never version control.
        secret.rename(lab/f"secret-negative-{len(list(lab.glob('secret-negative-*')))}.json")
    assert req("/v1/health")[0]==503
finally:
    if secret.exists() or secret.is_symlink():secret.rename(lab/"secret-negative-final.json")
    shadow.rename(secret)
assert req("/v1/health")[0]==200
# No credential value is present in gateway process environment or logs.
assert all(v.encode() not in (lab/"api.log").read_bytes() for v in json.loads(original).values())
# Controlled replacement of synthetic bank key: old signature fails closed;
# a re-signed historical observation conflicts rather than rewriting evidence.
sys.path.insert(0,str(ROOT/"sdk"))
from institutional import sign_bank_observation
wire=json.loads(sql("SELECT json_build_object('tenant',tenant_id,'reference',reference,'event_id',event_id,'sequence',sequence,'principal',json_build_object('asset',asset,'minor_units',units::text),'observed_at',extract(epoch FROM observed_at)::bigint,'status',status) FROM settlement.bank_event WHERE event_id='api-bank-event'"))
keys=json.loads(original)
old=sign_bank_observation(wire,base64.urlsafe_b64decode(keys["bank"]+"="))
assert req("/v1/webhooks/bank","POST",old)==(200,{"recorded":False,"mode":"LAB_ONLY"})
rotated={**keys,"bank":secrets.token_urlsafe(32)}
secret.rename(shadow)
try:
    fd=os.open(secret,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    with os.fdopen(fd,"w") as f:json.dump(rotated,f)
    assert req("/v1/health")[0]==200
    assert req("/v1/webhooks/bank","POST",old)[0]==401
    newer=sign_bank_observation(wire,base64.urlsafe_b64decode(rotated["bank"]+"="))
    assert req("/v1/webhooks/bank","POST",newer)[0]==409
finally:
    secret.rename(lab/"secret-replacement-test.json");shadow.rename(secret)
assert req("/v1/webhooks/bank","POST",old)==(200,{"recorded":False,"mode":"LAB_ONLY"})
assert sql("SELECT count(*) FROM settlement.bank_event WHERE event_id='api-bank-event'")=="1"
print("PASS protected file secrets, missing/symlink/hardlink/permissive/invalid/duplicate/all-zero/reused rejection; synthetic bank key replacement denies old tag, historical replay immutable; no raw keys in log")
# Single real slow-drip request cannot hold a slot indefinitely; no external target.
start=time.monotonic()
with socket.create_connection(("127.0.0.1",api_port),timeout=2) as conn:
    conn.sendall(b"GET /v1/live HTTP/1.1\r\nHost: 127.0.0.1:"+str(api_port).encode()+b"\r\nX-Slow: ")
    closed=False
    for _ in range(9):
        time.sleep(.8)
        try:conn.sendall(b"a");conn.settimeout(.1);closed=conn.recv(1)==b""
        except socket.timeout:continue
        except (BrokenPipeError,ConnectionResetError):closed=True
        if closed:break
    assert closed and time.monotonic()-start<7.5
assert req("/v1/health")[0]==200
print("PASS absolute framing deadline for slow request and service recovery")
# Role/ownership/search_path and actual negative authorizations.
def grants(path,port):
    checks=[
      "SELECT count(*) FROM pg_roles WHERE rolname LIKE 'lab_%' AND (rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls)",
      "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema','public') AND p.prosecdef AND (p.proconfig IS NULL OR NOT ('search_path=pg_catalog'=ANY(p.proconfig)) OR pg_get_userbyid(p.proowner)<>'dda_executor')",
      "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE n.nspname NOT IN ('pg_catalog','information_schema','public') AND p.prosecdef AND a.grantee=0 AND a.privilege_type='EXECUTE'",
      "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace CROSS JOIN LATERAL aclexplode(c.relacl) a WHERE n.nspname NOT IN ('pg_catalog','information_schema','public') AND a.grantee=0",
    ]
    assert all(sql(q,path,port)=="0" for q in checks)
    for role,query in [("lab_observer","SELECT * FROM ledger.journal"),("lab_fin_a","SELECT * FROM identity.auth_session"),("lab_client_op","SET ROLE dda_executor"),("lab_fin_b","SELECT orders.consume_local('00000000-0000-0000-0000-000000000001',1)"),("lab_observer","CREATE SCHEMA b18_forbidden")]:
        sql(query,path,port,role,fail=True)
    assert json.loads(sql("SELECT observability.snapshot()",path,port,"lab_observer"))["ledger"]["pending"]==0
    assert sql("SHOW listen_addresses",path,port)==""
    assert sql("SHOW fsync",path,port)=="on"
    assert sql("SHOW synchronous_commit",path,port)=="on"
grants(source,source_port)
print("PASS actual source role, SECURITY DEFINER, ACL and local durable configuration audit")
# Data+schema dump and globals hash for comparison only; dump bytes stay local.
def snapshot(path,port,name):
    d=run(pg_cmd("pg_dump",path,port)+["--format=plain","--restrict-key=DDARecoveryB18Comparison","--dbname=postgres"],timeout=30).stdout
    g=run(pg_cmd("pg_dumpall",path,port)+["--globals-only","--no-role-passwords","--restrict-key=DDARecoveryB18Comparison"],timeout=30).stdout
    (lab/(name+".dump.sql")).write_bytes(d)
    (lab/(name+".globals.sql")).write_bytes(g)
    return {"database_sha256":hashlib.sha256(d).hexdigest(),"roles_sha256":hashlib.sha256(g).hexdigest(),"database_bytes":len(d)}
before=snapshot(source,source_port,"source-before")
# Add no writes to source after capture; live source is quiescent.
t=time.monotonic()
run(pg_cmd("pg_basebackup",source,source_port)+["-D",backup,"--wal-method=stream","--checkpoint=fast","--manifest-checksums=SHA256"],timeout=90)
backup_seconds=time.monotonic()-t
verified=run([PG/"pg_verifybackup",backup],timeout=60)
assert b"backup successfully verified" in verified.stdout.lower()
manifest_hash=hashlib.sha256((backup/"backup_manifest").read_bytes()).hexdigest()
print("PASS online physical backup + WAL + pg_verifybackup SHA256 manifest")
def start_restore():
    run([PG/"pg_ctl","-D",data,"-l",restore/"postgres.log","-o",f"-k {restored_socket} -h '' -p {restored_port}","-w","start"])
def stop_restore(mode="fast"):
    if (data/"postmaster.pid").exists():run([PG/"pg_ctl","-D",data,"-m",mode,"-w","stop"])
t=time.monotonic()
shutil.copytree(backup,data)
try:
    start_restore()
    restored=snapshot(restored_socket,restored_port,"restored-before")
    assert restored==before,(restored,before)
    grants(restored_socket,restored_port)
    restore_seconds=time.monotonic()-t
    print("PASS isolated physical restore; complete schema/data and global roles byte-identical; runtime ACLs tested")
    # Recovered database only: exercise actual scoped ledger with synthetic OWN accounts.
    def rsql(q,role=admin,fail=False):return sql(q,restored_socket,restored_port,role,fail)
    rsql("INSERT INTO ledger.account VALUES ('a','b18_own_cash','USD','OWN_CASH'),('a','b18_own_expense','USD','OWN_EXPENSE')")
    session="00000000-0000-0000-0000-000000000001"
    lines='[{"account":"b18_own_expense","asset":"USD","side":"D","units":"7"},{"account":"b18_own_cash","asset":"USD","side":"C","units":"7"}]'
    def post(key,payload=lines,role="lab_fin_a",fail=False):
        return rsql(f"SELECT ledger.post_scoped('{session}','{key}','{payload}'::jsonb)",role,fail)
    with ThreadPoolExecutor(max_workers=6) as pool:
        ids=list(pool.map(lambda _:post("b18-committed"),range(6)))
    assert len(set(ids))==1 and ids[0].isdigit()
    assert rsql("SELECT count(*) FROM ledger.journal WHERE idempotency_key='b18-committed'")=="1"
    assert rsql(f"SELECT count(*) FROM ledger.outbox WHERE journal_id={ids[0]}")=="1"
    post("b18-committed",lines.replace('"7"','"8"'),fail=True)
    post("b18-cross-tenant",role="lab_fin_b",fail=True)
    print("PASS 6 concurrent identical journal requests -> one journal, one outbox; conflicting/cross-tenant denied")
    # Simulate abrupt recovery during uncommitted real ledger operation on copy only.
    tx=pg_cmd("psql",restored_socket,restored_port,"lab_fin_a")+["-X","-qAt","-v","ON_ERROR_STOP=1","-d","postgres","-c",f"BEGIN; SELECT ledger.post_scoped('{session}','b18-uncommitted','{lines}'::jsonb); SELECT pg_sleep(30); COMMIT;"]
    with subprocess.Popen([str(x) for x in tx],stdout=subprocess.PIPE,stderr=subprocess.PIPE) as child:
        try:
            for _ in range(80):
                if rsql("SELECT count(*) FROM pg_stat_activity WHERE usename='lab_fin_a' AND wait_event='PgSleep'")=="1":break
                time.sleep(.05)
            else:raise AssertionError("uncommitted transaction not observed")
            assert rsql("SELECT count(*) FROM ledger.journal WHERE idempotency_key='b18-uncommitted'")=="0"
            t=time.monotonic();stop_restore("immediate")
            child.communicate(timeout=10);assert child.returncode!=0
            start_restore()
            crash_seconds=time.monotonic()-t
        finally:
            if child.poll() is None:child.terminate();child.communicate(timeout=10)
    assert rsql("SELECT count(*) FROM ledger.journal WHERE idempotency_key='b18-uncommitted'")=="0"
    assert rsql(f"SELECT count(*) FROM ledger.journal WHERE journal_id={ids[0]}")=="1"
    assert rsql(f"SELECT count(*) FROM ledger.outbox WHERE journal_id={ids[0]}")=="1"
    assert rsql("SELECT count(*) FROM (SELECT tenant_id,journal_id,asset FROM ledger.posting GROUP BY tenant_id,journal_id,asset HAVING sum(CASE WHEN side='D' THEN units ELSE -units END)<>0) x")=="0"
    assert post("b18-committed")==ids[0]
    assert rsql(f"SELECT ledger.consume_verified('{session}',100)","lab_fin_a")=="1"
    assert rsql(f"SELECT ledger.consume_verified('{session}',100)","lab_fin_a")=="0"
    print("PASS actual immediate stop/restart WAL recovery: committed journal/outbox preserved, uncommitted rolled back, balanced, idempotent replay and projection")
finally:stop_restore()
assert snapshot(source,source_port,"source-after")==before
assert hashlib.sha256((backup/"backup_manifest").read_bytes()).hexdigest()==manifest_hash
run([PG/"pg_verifybackup",backup],timeout=60)
print("PASS original source unchanged; original physical backup still verifies")
print(json.dumps({"mode":"LAB_ONLY","backup_manifest_sha256":manifest_hash,"snapshot":before,"backup_seconds":round(backup_seconds,3),"restore_verified_seconds":round(restore_seconds,3),"crash_restart_seconds":round(crash_seconds,3),"observed_rpo_committed_rows_lost":0,"rpo_scope":"quiescent source physical backup and isolated committed transaction; not an ongoing backup SLA","real_funds":False},sort_keys=True))

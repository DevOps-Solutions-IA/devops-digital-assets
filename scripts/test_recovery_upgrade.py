"""Restore a preserved stopped B15/F01-011/012 financial laboratory into a new copy, then apply additive 18/19 migrations."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

root=Path(__file__).resolve().parents[1]
pg=Path("/usr/lib/postgresql/18/bin")
parser=argparse.ArgumentParser()
parser.add_argument("--source",required=True,type=Path)
args=parser.parse_args()
source=args.source.resolve()
assert source.parent==root/"target" and source.name.startswith("pg-financial-closure.")
assert not (source/"data/postmaster.pid").exists()
def run(args,timeout=30):
    r=subprocess.run([str(x) for x in args],capture_output=True,timeout=timeout)
    if r.returncode:raise RuntimeError(Path(str(args[0])).name+" failed "+str(r.returncode))
    return r.stdout
def files(directory):
    result={}
    for p in sorted(directory.rglob("*")):
        assert not p.is_symlink()
        if p.is_file():
            with p.open("rb") as f:result[p.relative_to(directory).as_posix()]=hashlib.file_digest(f,"sha256").hexdigest()
    return result
before=files(source/"data")
assert b"shut down" in run([pg/"pg_controldata",source/"data"])
lab=Path(tempfile.mkdtemp(prefix="pg-financial-upgrade-",dir=root/"target"))
lab.chmod(0o700);(lab/"socket").mkdir(mode=0o700)
data=lab/"data"
shutil.copytree(source/"data",data)
assert files(data)==before
port=55495
admin=os.getlogin() if os.isatty(0) else subprocess.check_output(["id","-un"],text=True).strip()
def sql(q=None,file=None):
    cmd=[pg/"psql","-X","-qAt","-w","-h",lab/"socket","-p",str(port),"-U",admin,"-d","postgres","-v","ON_ERROR_STOP=1"]
    return run(cmd+(["-c",q] if q else ["-f",file])).decode().strip()
def snapshot(tables):
    out={}
    for table in tables:
        assert re.fullmatch("[a-z_][a-z0-9_]*\\.[a-z_][a-z0-9_]*",table)
        rows=sql(f'SELECT to_jsonb(x)::text FROM {table} x ORDER BY to_jsonb(x)::text COLLATE "C"')
        out[table]={"rows":0 if not rows else len(rows.splitlines()),"sha256":hashlib.sha256(rows.encode()).hexdigest()}
    return out
try:
    run([pg/"pg_ctl","-D",data,"-l",lab/"postgres.log","-o",f"-k {lab/'socket'} -h '' -p {port}","-w","start"])
    tables=sql("SELECT schemaname||'.'||tablename FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema','public') ORDER BY 1").splitlines()
    a=snapshot(tables)
    assert a["financial_policy.lab_document"]["rows"]>=2
    assert a["settlement.reconciliation"]["rows"]>=1
    sql(file=root/"database/migrations/0018_institutional_api.sql")
    sql(file=root/"database/migrations/0019_observability.sql")
    b=snapshot(tables)
    assert a==b
    assert sql("SELECT to_regprocedure('observability.api_ready()') IS NOT NULL")=="t"
    assert sql("SELECT count(*) FROM (SELECT tenant_id,journal_id,asset FROM ledger.posting GROUP BY tenant_id,journal_id,asset HAVING sum(CASE WHEN side='D' THEN units ELSE -units END)<>0) q")=="0"
    (lab/"comparison.json").write_text(json.dumps(a,sort_keys=True,indent=2)+"\n")
    print(json.dumps({"source":source.name,"copy":lab.name,"original_tables":len(tables),"original_rows":sum(x["rows"] for x in a.values()),"fiscal_documents":a["financial_policy.lab_document"]["rows"],"reconciliation_rows":a["settlement.reconciliation"]["rows"],"comparison_sha256":hashlib.sha256((lab/"comparison.json").read_bytes()).hexdigest(),"data_unchanged_after_additive_upgrade":True},sort_keys=True))
finally:
    if (data/"postmaster.pid").exists():run([pg/"pg_ctl","-D",data,"-m","fast","-w","stop"])
assert files(source/"data")==before
print("PASS original stopped source files unchanged, historical complete financial rows recovered and preserved after 0018/0019")

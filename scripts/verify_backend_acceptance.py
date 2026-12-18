"""Verify B19 recorded local outcomes, not an owner ratification or certification."""
import argparse
from pathlib import Path
import hashlib
import json
import math

REQUIRED = {
    "rust","python","postgres_lab","postgres_residual","rust_postgres","oidc_binding",
    "oidc_http","oidc_signatures","compliance_intent","order_approval","settlement",
    "lifecycle_integrated","policy_registry","financial_closure","financial-current-attempt1",
    "institutional-current-attempt2","fmt","clippy","build","governance","openapi",
    "inventory","sbom-identity"
}
LOAD = {"liveness":(200,4,250), "readiness":(120,4,1000),
        "real_oidc_quote_read":(4,2,1000), "operator_role_negative":(4,2,1000),
        "approver_order_and_signed_event":(8,2,1000),
        "signed_bank_idempotent_replay":(40,4,1000), "cross_tenant_negative":(8,4,1000)}

def verify(directory):
    exits={}
    for line in (directory/"regression-exits.txt").read_text().splitlines():
        _,name,code=line.split()
        assert name not in exits,name
        exits[name]=int(code)
    assert REQUIRED<=exits.keys() and all(exits[x]==0 for x in REQUIRED)
    # The originally failed test stays part of the record.
    assert exits["institutional-current-attempt1"]!=0
    failed=(directory/"institutional-current-attempt1.txt").read_text()
    assert "HTTP_403" in failed and "AssertionError" in failed
    final=(directory/"institutional-current-attempt2.txt").read_text()
    loads={}
    for line in final.splitlines():
        if not line.startswith("B19_LOAD {"):continue
        row=json.loads(line.removeprefix("B19_LOAD "))
        name=row["name"]
        assert name in LOAD and name not in loads
        count,concurrency,budget=LOAD[name]
        assert (row["count"],row["concurrency"],row["budget_ms"])==(count,concurrency,budget)
        samples=row.pop("samples")
        assert len(samples)==count and [x["sequence"] for x in samples]==list(range(count))
        assert all(x["outcome"]=="EXPECTED" and 0<=x["duration_ms"] for x in samples)
        assert row["expected"]==count
        sorted_ms=sorted(x["duration_ms"] for x in samples)
        assert row["p95_ms"]==sorted_ms[math.ceil(.95*count)-1]<=budget
        assert row["max_ms"]==sorted_ms[-1]
        loads[name]=row
    assert set(loads)==set(LOAD) and "B19_LOAD PASS 384 bounded requests" in final
    recover=[json.loads(s) for s in final.splitlines() if s.startswith('{"backup_manifest_sha256"')]
    assert len(recover)==1
    r=recover[0]
    assert r["mode"]=="LAB_ONLY" and r["real_funds"] is False
    assert r["observed_rpo_committed_rows_lost"]==0
    assert 0<r["restore_verified_seconds"]<=10 and 0<r["crash_restart_seconds"]<=5
    for marker in ("actual gateway saturation and recovery","real lock failure persisted across restart",
                   "isolated physical restore","committed journal/outbox preserved, uncommitted rolled back",
                   "6 concurrent identical journal requests -> one journal, one outbox"):
        assert marker in final,marker
    financial=(directory/"financial-current-attempt1.txt").read_text()
    for marker in ("all 19 migrations applied","Anvil zero-value commitment",
                   "uncertain no retry","dual authorized laboratory return",
                   "concurrent outbox consume","immutable RFQ provenance","fiscal invoice and linked credit"):
        assert marker in financial,marker
    assert "74 passed; 0 failed" in (directory/"rust.txt").read_text()
    assert "Ran 38 tests" in (directory/"python.txt").read_text()
    assert "PASS SBOM components: 171" in (directory/"inventory.txt").read_text()
    return {"result":"MEASURED_LOCAL_PASS_ONLY","mode":"LAB_ONLY","real_funds":False,
            "ratification":"owner decision recorded separately","requests":sum(x["count"] for x in loads.values()),
            "expected":sum(x["expected"] for x in loads.values()),"load":loads,"recovery":r,
            "required_exit_zero":len(REQUIRED),"preserved_failed_attempts":{"institutional-current-attempt1":exits["institutional-current-attempt1"]},
            "raw_evidence_sha256":{p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(directory.glob("*.txt")) if p.name!="measurement-verification.txt"}}

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--evidence",type=Path,required=True)
    args=parser.parse_args()
    print(json.dumps(verify(args.evidence),sort_keys=True,indent=2))

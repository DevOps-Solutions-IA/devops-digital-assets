"""Read-only final F01 local gate. It neither closes a phase nor certifies production."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import projectctl as pc
from verify_backend_acceptance import verify as verify_backend

def evaluate(root, candidate):
    h=pc.verify_chain(root)
    pc.verify_history(root)
    s=h["state"]
    pc.require(s["phase_states"]==pc.OPEN_PHASES and len(s["contract_states"])==19
               and set(s["contract_states"].values())=={"DOMAIN_LOCAL_PASS"},"unclosed domains or wrong phase")
    pc.require(s["decision"]=="NO_GO_REAL_FUNDS","funds prohibited")
    owner=pc.read_json(pc.safe_path(root,pc.CLOSE_OWNER))
    base=owner["authorization_baseline"]
    pc.require(owner["decision"]=="D008" and owner["scope"]=="F01_LOCAL_CLOSED_ONLY","owner scope")
    pc.require(pc.GIT_SHA.fullmatch(base) and pc.GIT_SHA.fullmatch(candidate),"candidate identity")
    pc.require(subprocess.run(["git","-C",str(root),"merge-base","--is-ancestor",base,candidate],capture_output=True).returncode==0,"candidate ancestry")
    touched=pc.git_text(root,"diff","--name-only",base,candidate).splitlines()
    allowed={"scripts/projectctl.py","scripts/verify_f01_gate.py","tests/test_projectctl.py","tests/test_phasectl.py",
             "governance/CLI-RUNBOOK.md","governance/WORKFLOW.md","governance/DECISIONS.json"}
    pc.require(all(p in allowed or p.startswith("evidence/f01-017/") for p in touched),"non-governance change from accepted backend")
    manifest=pc.read_json(pc.safe_path(root,"evidence/f01-015/manifest.json"))
    for path,expected in manifest["artifacts"].items():
        pc.require(pc.file_digest(pc.safe_path(root,path))==expected,"backend manifest mismatch")
    measurement=pc.read_json(pc.safe_path(root,"evidence/f01-015/measurement-verification.txt"))
    recomputed=verify_backend(root/"evidence/f01-015")
    for k,v in measurement.items():
        if k=="raw_evidence_sha256":
            pc.require(all(recomputed[k][p]==sha for p,sha in v.items()),"measurement raw evidence changed")
        else:
            pc.require(recomputed[k]==v,"measurement changed")
    rat=pc.read_json(pc.safe_path(root,"evidence/f01-016/owner-ratification.json"))
    pc.require(rat["decision_id"]=="D007" and rat["contract_result"]=="DOMAIN_LOCAL_PASS" and rat["scope"]=="B19 laboratory technical contract only","B19 ratification absent")
    pc.require(not rat["phase_release_authorized"] and not rat["real_funds_authorized"],"D007 scope")
    for line in pc.safe_path(root,"evidence/f01-015/release.sha256").read_text().splitlines():
        sha,path=line.split()
        pc.require(pc.SHA.fullmatch(sha) and pc.file_digest(pc.safe_path(root,path))==sha,"release hash mismatch")
    pc.require(pc.safe_path(root,"evidence/f01-015/sbom.cdx.json").read_bytes()==pc.safe_path(root,"evidence/f01-014/sbom.cdx.json").read_bytes(),"SBOM changed")
    delivery=pc.read_json(pc.safe_path(root,"governance/DELIVERY.json"))
    pc.require(delivery["sequence"][5]["status"]=="BUILD_LOCAL_PASS_PUBLISHED_REVIEWED_OWNER_RATIFIED" and delivery["sequence"][6]["status"]=="BLOCKED","delivery gate")
    backup=pc.read_json(pc.safe_path(root,"evidence/f01-017/preflight-backup-restore.json"))
    pc.require(backup["result"]=="PASS_ISOLATED_RESTORE" and backup["restored_commit"]==base and backup["journal_head"]==h["digest"],"preflight backup proof")
    report=pc.safe_path(root,"evidence/f01-017/governance-tests-final.txt").read_text()
    exits=pc.read_json(pc.safe_path(root,"evidence/f01-017/governance-exits-final.json"))
    pc.require(exits=={"python_unittest":0,"governance_verify":0} and re.search(r"Ran [1-9][0-9]+ tests",report) and report.rstrip().endswith("OK"),"governance regression proof")
    review_text=pc.safe_path(root,"evidence/f01-015/REVISION.md").read_text()
    pc.require("no new critical technical defect identified" in review_text,"B19 review absent")
    return {"schema":1,"result":"LOCAL_GATE_PASS","journal_head":h["digest"],"technical_candidate":candidate,
        "owner_authorization_sha256":pc.file_digest(pc.safe_path(root,pc.CLOSE_OWNER)),
        "contracts":19,"ratification":"D007","funds":False,"f02":False,"main":False,"phase_release_scope":"F01_LOCAL_ONLY",
        "checked_release":True,"checked_evidence_manifest":True,"checked_backup_restore":True,"checked_governance_regression":True,
        "checked_dependency_continuity":True,"critical_local_defects":0,
        "limitations":"Laboratory only; two independent E2Es, short bounded load, no production SLA, remote CI, independent external certification or off-host DR."}
if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--candidate",required=True)
    a=p.parse_args()
    print(json.dumps(evaluate(pc.ROOT,a.candidate),indent=2,sort_keys=True))

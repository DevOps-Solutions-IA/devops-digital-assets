"""Read-only F02 admission from the exact locally closed F01 anchor."""
import argparse
import json
import re
import subprocess
import projectctl as pc

def evaluate(root,candidate):
    head=pc.verify_chain(root)
    pc.verify_history(root)
    state=head["state"]
    pc.require(state["phase_states"]==pc.CLOSED_PHASES and state["last_checkpoint"]=="memory/checkpoints/F01-017-PUBLISHED.json","F01 closure checkpoint required")
    pc.require(len(state["contract_states"])==19 and set(state["contract_states"].values())=={"DOMAIN_LOCAL_PASS"},"F01 contracts incomplete")
    pc.require(state["decision"]=="NO_GO_REAL_FUNDS","funds blocked")
    auth=pc.read_json(pc.safe_path(root,pc.F02_AUTH))
    pc.require(auth["decision"]=="D009" and auth["base_sha"]==pc.F02_BASE and auth["publication_ref"]=="refs/heads/phase/f02-enterprise-frontend","owner scope")
    pc.require(pc.GIT_SHA.fullmatch(candidate),"candidate invalid")
    pc.require(subprocess.run(["git","-C",str(root),"merge-base","--is-ancestor",pc.F02_BASE,candidate],capture_output=True).returncode==0,"F01 anchor")
    touched=pc.git_text(root,"diff","--name-only",pc.F02_BASE,candidate).splitlines()
    allowed={"AGENTS.md","governance/PROJECT.json","governance/DECISIONS.json","governance/WORKFLOW.md","governance/MASTER-PROMPT.md","governance/CLI-RUNBOOK.md","governance/MEMORY.md",
        "scripts/projectctl.py","scripts/phasectl.py","scripts/verify_f02_admission.py","tests/test_projectctl.py"}
    pc.require(all(p in allowed or p.startswith("evidence/f02-001/") for p in touched),"F01 technical sources changed before F02")
    receipt=pc.read_json(pc.safe_path(root,"evidence/f01-017-publication/receipt.json"))
    pc.require(receipt["publication"]=="FAST_FORWARD_D006_F01_LOCAL_CLOSED_D008" and receipt["git_ls_remote"]=="PASS_MATCH" and receipt["github_connector_fetch"]=="PASS_MATCH","F01 publication")
    for line in pc.safe_path(root,"evidence/f01-015/release.sha256").read_text().splitlines():
        digest,path=line.split()
        pc.require(pc.SHA.fullmatch(digest) and pc.file_digest(pc.safe_path(root,path))==digest,"backend Release changed")
    tests=pc.safe_path(root,"evidence/f02-001/governance-tests.txt").read_text()
    pc.require(re.search(r"Ran [1-9][0-9]+ tests",tests) and tests.rstrip().endswith("OK"),"governance tests")
    pc.require(pc.read_json(pc.safe_path(root,"evidence/f02-001/exits.json"))=={"governance":0,"unittest":0},"governance exit")
    return {"schema":1,"result":"F02_ADMISSION_PASS","journal_head":head["digest"],"base_sha":pc.F02_BASE,
        "candidate_sha":candidate,"contracts_f01":19,"contracts_f02":7,"owner_sha256":pc.file_digest(pc.safe_path(root,pc.F02_AUTH)),
        "backend_release_hashes_verified":True,"real_funds":False,"f03":False,"f04":False,"main":False,"environment":"LAB_ONLY"}
if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument("--candidate",required=True)
    print(json.dumps(evaluate(pc.ROOT,parser.parse_args().candidate),sort_keys=True,indent=2))

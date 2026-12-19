"""Read-only local plan and gate inspection; never certifies a phase."""
import argparse
import json
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def load(path, root=ROOT):
    return json.loads((root / path).read_text(encoding="utf-8"))
def validate(project, plan, state, root=ROOT):
    ids = [p["id"] for p in plan["phases"]]
    if ids != project["phase_order"] or ids != list(state["phase_states"]):
        raise ValueError("phase order mismatch")
    contracts = [c for p in plan["phases"] for c in p["contracts"]]
    if len({c["id"] for c in contracts}) != len(contracts) or any(not c["acceptance"].strip() for c in contracts):
        raise ValueError("invalid contracts")
    if project["environment"] != "LAB_ONLY" or project["execution_mode"] != "LOCAL_ONLY" or project["production_authorized"] is not False:
        raise ValueError("laboratory gate")
    if project.get("limits", {}).get("remote_writes", False):
        expected = {"mode":"OWNER_AUTHORIZED_PHASE_BRANCH","repository":"DevOps-Solutions-IA/devops-digital-assets","ref":"refs/heads/phase/f01-financial-backend","force":False,"merge_main":False,"deployment":False,"requires_verified_build":True,"requires_sanitized_history":True}
        f02_expected={**expected,"ref":"refs/heads/phase/f02-enterprise-frontend"}
        if project.get("publication") not in (expected,f02_expected):
            raise ValueError("publication scope")
        if state["active_phase"]=="F02" and project.get("publication")!=f02_expected:
            raise ValueError("F02 publication scope")
    if state["decision"] != "NO_GO_REAL_FUNDS":
        raise ValueError("real funds forbidden")
    if any(state["phase_states"][p] != "BLOCKED" for p in ("F03", "F04")):
        raise ValueError("external phase locked")
    if state["active_phase"] not in ids[:3]:
        raise ValueError("invalid active phase")
    for i, p in enumerate(ids[:3]):
        s = state["phase_states"][p]
        if s not in {"NOT_STARTED","IN_PROGRESS","LOCAL_PASS","LOCAL_CLOSED","BLOCKED"}:
            raise ValueError("unknown state")
        if i and s != "BLOCKED" and state["phase_states"][ids[i-1]] != "LOCAL_CLOSED":
            raise ValueError("predecessor not closed")
    if state["phase_states"][state["active_phase"]] not in {"IN_PROGRESS","LOCAL_PASS","LOCAL_CLOSED"}:
        raise ValueError("active phase invalid")
    checkpoint = (root / state["last_checkpoint"]).resolve()
    if not checkpoint.is_relative_to((root / "memory/checkpoints").resolve()) or not checkpoint.is_file():
        raise ValueError("checkpoint missing or outside scope")
    return len(contracts)
def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("command", choices=["status","plan"])
    parser.add_argument("phase", nargs="?")
    args=parser.parse_args()
    project=load("governance/PROJECT.json"); plan=load("governance/phase-contracts.json"); state=load("memory/ACTUAL.json")
    count=validate(project,plan,state)
    if args.command=="status":
        print(json.dumps({"mode":project["execution_mode"],"contracts":count,"active":state["active_phase"],"states":state["phase_states"],"decision":state["decision"],"checkpoint":state["last_checkpoint"],"blockers":state["blockers"]},indent=2,ensure_ascii=False))
    else:
        phases=[p for p in plan["phases"] if p["id"]==args.phase]
        if not phases: parser.error("valid phase required")
        print(json.dumps(phases[0],indent=2,ensure_ascii=False))
if __name__=="__main__": main()

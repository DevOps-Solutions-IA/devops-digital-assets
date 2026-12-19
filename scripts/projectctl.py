#!/usr/bin/env python3
"""Provider-neutral local continuity controller. No network or financial actions."""
import argparse
import contextlib
import datetime as dt
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from phasectl import validate

ROOT = Path(__file__).resolve().parents[1]
SHA = re.compile(r"^[0-9a-f]{64}$")
GIT_SHA = re.compile(r"^[0-9a-f]{40}$")
KINDS = {"BOOTSTRAP", "PROGRESS", "BLOCKER", "DECISION", "HANDOFF", "RECOVERY", "F01_CLOSE", "F02_OPEN", "U01_CLOSE", "U02_CLOSE"}
OPEN_PHASES = {"F00":"LOCAL_CLOSED","F01":"IN_PROGRESS","F02":"BLOCKED","F03":"BLOCKED","F04":"BLOCKED"}
CLOSED_PHASES = {**OPEN_PHASES,"F01":"LOCAL_CLOSED"}
F02_PHASES = {**CLOSED_PHASES,"F02":"IN_PROGRESS"}
F02_BASE = "a2e7f82fd6687c81c5bc26c0e5172f82cffd2e44"
F02_AUTH = "evidence/f02-001/authorization.json"
F02_GATE = "evidence/f02-001/admission-gate.json"
F02_REVIEW = "evidence/f02-001/admission-review.json"
F02_REQUIRED = {F02_AUTH,F02_GATE,F02_REVIEW}
F02_CONTRACTS = {f"U{i:02d}" for i in range(1,8)}
U01_CANDIDATE = "fd01a4119556a14d3261bfca512dfabdf0265066"
U01_PUBLISHED = "03b4ba09734c485a00da87a22d2f29e1576f0ada"
U01_OWNER = "evidence/f02-003/owner-approval.json"
U01_GATE = "evidence/f02-003/gate.json"
U01_REVIEW = "evidence/f02-003/review.json"
U01_REQUIRED = {U01_OWNER,U01_GATE,U01_REVIEW}
U02_BASE = "444c55d4ec6502e33e93979ffc177821d29e8550"
U02_GATE = "evidence/f02-004/gate.json"
U02_GATE_REVIEW = "evidence/f02-004/gate-review.json"
U02_REVIEW = "evidence/f02-004/review.json"
U02_MANIFEST = "evidence/f02-004/manifest.json"
U02_RESULTS = "evidence/f02-004/results.json"
U02_REQUIRED = {U02_GATE,U02_GATE_REVIEW,U02_REVIEW,U02_MANIFEST,U02_RESULTS}


CLOSE_OWNER = "evidence/f01-017/owner-authorization.json"
CLOSE_GATE = "evidence/f01-017/gate.json"
CLOSE_REVIEW = "evidence/f01-017/review.json"
CLOSE_REQUIRED = {CLOSE_OWNER,CLOSE_GATE,CLOSE_REVIEW}
STATUSES = {"NOT_STARTED", "IN_PROGRESS", "PARTIAL_LOCAL_PASS", "DOMAIN_LOCAL_PASS", "BLOCKED", "FAIL"}
HISTORICAL = {
    "0826cce860245c4c16a9fe5bef123d58d0bc3c95": "evidence/f00-local/manifest.json",
    "6780a01efc4cedab388125497053ce7cc7010de7": "evidence/f01-001/manifest.json",
}

class IntegrityError(ValueError):
    pass

def require(condition, message):
    if not condition:
        raise IntegrityError(message)

def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False).encode("utf-8")

def digest(data):
    return hashlib.sha256(data).hexdigest()

def file_digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def read_json(path):
    def unique(pairs):
        result = {}
        for key, value in pairs:
            require(key not in result, "duplicate JSON key")
            result[key] = value
        return result
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)

def atomic_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(prefix=".pending-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(canonical(value) + b"\n")
            f.flush()
            os.fsync(f.fileno())
        os.replace(name, path)
        dirfd = os.open(path.parent, os.O_DIRECTORY)
        try:
            os.fsync(dirfd)
        finally:
            os.close(dirfd)
    finally:
        if os.path.exists(name):
            os.unlink(name)

def safe_path(root, relative):
    require(isinstance(relative, str) and relative and not Path(relative).is_absolute(), "invalid artifact path")
    path = root / relative
    require(".." not in Path(relative).parts and path.resolve().is_relative_to(root.resolve()), "artifact outside root")
    require(not any((root.joinpath(*Path(relative).parts[:i])).is_symlink() for i in range(1,len(Path(relative).parts)+1)), "artifact symlink")
    require(path.is_file(), "artifact missing: " + relative)
    return path

def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], stderr=subprocess.PIPE)

def git_text(root,*args):
    return git(root,*args).decode().strip()

@contextlib.contextmanager
def lock(root):
    directory = root / "target"
    directory.mkdir(exist_ok=True)
    with (directory / "projectctl.lock").open("a") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        yield

def validate_state(root, state):
    project = read_json(root / "governance/PROJECT.json")
    plan = read_json(root / "governance/phase-contracts.json")
    validate(project, plan, state, root)
    require(project.get("governance_version") == 3 and project.get("agent_policy") == "provider-neutral", "policy version")
    require(state["phase_states"] in (OPEN_PHASES,CLOSED_PHASES,F02_PHASES), "phase transition not authorized by V3")
    if state["phase_states"]==F02_PHASES:
        require(state.get("schema_version")==3 and state["active_phase"]=="F02","F02 state version or active phase")
        frontend=state.get("frontend_contract_states",{})
        require(set(frontend)==F02_CONTRACTS and set(frontend.values())<=STATUSES,"F02 contract scope/status")
    else:
        require(state.get("schema_version")==2 and state["active_phase"]=="F01" and "frontend_contract_states" not in state, "F01 state version or active phase")
    contracts = {c["id"] for p in plan["phases"] if p["id"] == "F01" for c in p["contracts"]}
    actual = state.get("contract_states", {})
    require(set(actual) == contracts and set(actual.values()) <= STATUSES, "contract scope/status")
    if state["phase_states"] in (CLOSED_PHASES,F02_PHASES):
        require(len(actual)==19 and set(actual.values())=={"DOMAIN_LOCAL_PASS"}, "closed F01 requires all 19 domains")
    require(isinstance(state.get("blockers"), list) and all(isinstance(x,str) and x.strip() for x in state["blockers"]), "invalid blockers")
    require(isinstance(state.get("next_action"),str) and state["next_action"].strip(), "missing next action")
    return len(contracts)

def verify_history(root):
    count=0
    for commit, manifest in HISTORICAL.items():
        require(git_text(root,"rev-parse",commit+"^{commit}")==commit,"historical commit")
        mapping=json.loads(git(root,"show",commit+":"+manifest))
        for relative, expected in mapping.items():
            require(isinstance(expected,str) and SHA.fullmatch(expected), "invalid historical digest")
            require(not Path(relative).is_absolute() and ".." not in Path(relative).parts, "invalid historical path")
            require(digest(git(root,"show",commit+":"+relative))==expected, "historical artifact mismatch: "+relative)
            count+=1
    return count

def closed_evidence(root, previous, state, baseline, hashes):
    """Verify immutable committed closure proof, including when restoring without build outputs."""
    require(previous is not None and previous["state"]["phase_states"]==OPEN_PHASES, "F01 closure predecessor")
    require(state["phase_states"]==CLOSED_PHASES, "only F01 may close")
    require(previous["state"]["contract_states"]==state["contract_states"] and
            len(state["contract_states"])==19 and set(state["contract_states"].values())=={"DOMAIN_LOCAL_PASS"}, "F01 incomplete domains")
    require(CLOSE_REQUIRED <= hashes.keys(), "F01 closure authorization/gate/review missing")
    objects={}
    for path in CLOSE_REQUIRED:
        data=git(root,"show",baseline+":"+path)
        require(digest(data)==hashes[path], "F01 closure proof not committed or changed: "+path)
        objects[path]=json.loads(data)
    owner,gate,review=(objects[x] for x in (CLOSE_OWNER,CLOSE_GATE,CLOSE_REVIEW))
    require(owner.get("schema")==1 and owner.get("decision")=="D008" and owner.get("scope")=="F01_LOCAL_CLOSED_ONLY"
            and owner.get("answer")=="Sí, autorizo cierre global local F01 y revisión separada"
            and owner.get("separate_read_only_review") is True and owner.get("publication_d006") is True, "F01 owner authorization invalid")
    require(all(owner.get(k) is False for k in ("f02","main","production","real_funds","external_certification")), "F01 owner scope invalid")
    require(gate.get("schema")==1 and gate.get("result")=="LOCAL_GATE_PASS" and gate.get("journal_head")==previous["digest"]
            and gate.get("contracts")==19 and gate.get("ratification")=="D007" and gate.get("funds") is False
            and gate.get("f02") is False and gate.get("main") is False and gate.get("phase_release_scope")=="F01_LOCAL_ONLY", "F01 gate invalid/stale")
    candidate=gate.get("technical_candidate")
    require(isinstance(candidate,str) and GIT_SHA.fullmatch(candidate), "F01 review candidate invalid")
    require(review.get("schema")==1 and review.get("candidate_sha")==candidate and review.get("result")=="F01_LOCAL_GATE_PASS"
            and review.get("reviewer")=="/root/revision_f01_gate" and review.get("read_only") is True
            and review.get("external_certification") is False, "F01 separate review absent or mismatched")
    require(gate.get("owner_authorization_sha256")==hashes[CLOSE_OWNER], "F01 owner gate mismatch")
    require(git_text(root,"rev-parse",candidate+"^{commit}")==candidate, "F01 candidate missing")
    touched=git_text(root,"diff","--name-only",candidate,baseline).splitlines()
    require(set(touched)=={CLOSE_GATE,CLOSE_REVIEW}, "F01 reviewed candidate altered")
    require(subprocess.run(["git","-C",str(root),"merge-base","--is-ancestor",candidate,baseline],capture_output=True).returncode==0,"F01 reviewed candidate not ancestor")
    require(gate.get("checked_release") is True and gate.get("checked_evidence_manifest") is True
            and gate.get("checked_backup_restore") is True and gate.get("checked_governance_regression") is True
            and gate.get("checked_dependency_continuity") is True and gate.get("critical_local_defects")==0, "F01 technical gate incomplete")

def f02_admission(root, previous, state, baseline, hashes):
    require(previous is not None and previous["state"]["phase_states"]==CLOSED_PHASES,"F02 requires closed F01")
    require(state["phase_states"]==F02_PHASES and previous["state"]["contract_states"]==state["contract_states"],"F02 admission scope")
    require(state["frontend_contract_states"]=={k:"NOT_STARTED" for k in sorted(F02_CONTRACTS)},"F02 must start with seven open contracts")
    require(F02_REQUIRED<=hashes.keys(),"F02 authorization/gate/review missing")
    proofs={}
    for path in F02_REQUIRED:
        data=git(root,"show",baseline+":"+path)
        require(digest(data)==hashes[path],"F02 proof not committed or changed")
        proofs[path]=json.loads(data)
    auth,gate,review=(proofs[x] for x in (F02_AUTH,F02_GATE,F02_REVIEW))
    require(auth.get("schema")==1 and auth.get("decision")=="D009" and auth.get("base_sha")==F02_BASE
        and auth.get("scope")=="F02_LOCAL_ONLY" and auth.get("publication_ref")=="refs/heads/phase/f02-enterprise-frontend"
        and auth.get("publication_and_review_answer")=="Sí, autorizo rama F02 y revisiones separadas"
        and auth.get("separate_read_only_review") is True,"F02 owner authorization invalid")
    require(all(auth.get(k) is False for k in ("force","main","production","real_funds","f03","f04")),"F02 owner scope invalid")
    require(gate.get("schema")==1 and gate.get("result")=="F02_ADMISSION_PASS" and gate.get("journal_head")==previous["digest"]
        and gate.get("base_sha")==F02_BASE and gate.get("contracts_f01")==19 and gate.get("contracts_f02")==7
        and gate.get("owner_sha256")==hashes[F02_AUTH] and gate.get("real_funds") is False,"F02 gate invalid/stale")
    candidate=gate.get("candidate_sha")
    require(isinstance(candidate,str) and GIT_SHA.fullmatch(candidate),"F02 candidate invalid")
    require(review.get("schema")==1 and review.get("reviewer")=="/root/revision_f02_admission"
        and review.get("candidate_sha")==candidate and review.get("result")=="F02_ADMISSION_PASS"
        and review.get("read_only") is True and review.get("external_certification") is False,"F02 review invalid")
    require(subprocess.run(["git","-C",str(root),"merge-base","--is-ancestor",F02_BASE,candidate],capture_output=True).returncode==0,"F02 candidate not descended from closed F01")
    require(subprocess.run(["git","-C",str(root),"merge-base","--is-ancestor",candidate,baseline],capture_output=True).returncode==0,"F02 reviewed candidate not ancestor")
    require(set(git_text(root,"diff","--name-only",candidate,baseline).splitlines())=={F02_GATE,F02_REVIEW},"F02 candidate modified after review")

def u01_transition(previous, state):
    require(previous is not None and previous["phase_states"]==F02_PHASES and state["phase_states"]==F02_PHASES,"U01 phase scope")
    require(previous["contract_states"]==state["contract_states"],"closed F01 immutable")
    old=previous["frontend_contract_states"]
    require(old["U01"]=="PARTIAL_LOCAL_PASS","U01 predecessor")
    require(state["frontend_contract_states"]=={**old,"U01":"DOMAIN_LOCAL_PASS"},"U01 only closure")
    require(all(old[k]=="NOT_STARTED" for k in old if k!="U01"),"U01 ordering")

def u01_closure(root, previous, state, baseline, hashes):
    require(previous is not None,"U01 missing predecessor")
    u01_transition(previous["state"],state)
    require(U01_REQUIRED<=hashes.keys(),"U01 proofs missing")
    proofs={}
    for path in U01_REQUIRED:
        data=git(root,"show",baseline+":"+path)
        require(digest(data)==hashes[path],"U01 proof not committed or changed")
        proofs[path]=json.loads(data)
    owner,gate,review=(proofs[x] for x in (U01_OWNER,U01_GATE,U01_REVIEW))
    require(owner.get("schema")==1 and owner.get("decision")=="D010" and owner.get("contract")=="U01"
        and owner.get("scope")=="U01_LOCAL_VISUAL_APPROVAL_ONLY" and owner.get("visual_approved") is True
        and owner.get("answer")=="Aprobado. Queda completamente aprobado, así que continuemos"
        and owner.get("candidate_sha")==U01_CANDIDATE and owner.get("published_checkpoint")==U01_PUBLISHED,"U01 owner approval invalid")
    require(all(owner.get(k) is False for k in ("main","production","real_funds","f03","f04")),"U01 owner scope invalid")
    require(gate.get("schema")==1 and gate.get("result")=="U01_LOCAL_GATE_PASS" and gate.get("journal_head")==previous["digest"]
        and gate.get("candidate_sha")==U01_CANDIDATE and gate.get("owner_sha256")==hashes[U01_OWNER]
        and gate.get("checked_manifest") is True and gate.get("checked_release") is True
        and gate.get("critical_local_defects")==0 and gate.get("funds") is False,"U01 gate invalid/stale")
    candidate=gate.get("technical_gate_candidate")
    require(isinstance(candidate,str) and GIT_SHA.fullmatch(candidate),"U01 gate candidate invalid")
    require(review.get("schema")==1 and review.get("reviewer")=="/root/revision_u01_gate" and review.get("candidate_sha")==candidate
        and review.get("result")=="U01_LOCAL_GATE_PASS" and review.get("read_only") is True and review.get("external_certification") is False,"U01 review absent or mismatched")
    for a,b in ((U01_CANDIDATE,U01_PUBLISHED),(U01_PUBLISHED,candidate),(candidate,baseline)):
        require(subprocess.run(["git","-C",str(root),"merge-base","--is-ancestor",a,b],capture_output=True).returncode==0,"U01 ancestor mismatch")
    require(set(git_text(root,"diff","--name-only",candidate,baseline).splitlines())=={U01_GATE,U01_REVIEW},"U01 gate candidate modified after review")
    require(not git_text(root,"diff","--name-only",U01_CANDIDATE,candidate,"--","apps/enterprise-web","packages/design-tokens","scripts/test_frontend_u01.sh"),"U01 implementation drift")
    prior=json.loads(git(root,"show",U01_PUBLISHED+":evidence/f02-002/review.json"))
    require(prior.get("candidate_sha")==U01_CANDIDATE and prior.get("reviewer")=="/root/revision_u01"
        and prior.get("read_only") is True and prior.get("external_certification") is False
        and prior.get("result")=="U01_PARTIAL_LOCAL_PASS_APT_FOR_D009_PUBLICATION" and prior.get("critical_local_findings_remaining")==0,"U01 prior technical review invalid")
    manifest=json.loads(git(root,"show",U01_PUBLISHED+":evidence/f02-002/manifest.json"))
    require(bool(manifest) and all(SHA.fullmatch(v) and digest(git(root,"show",U01_CANDIDATE+":"+p))==v for p,v in manifest.items()),"U01 technical manifest invalid")

def u02_transition(previous,state):
    require(previous is not None and previous["phase_states"]==F02_PHASES and state["phase_states"]==F02_PHASES,"U02 phase scope")
    require(previous["contract_states"]==state["contract_states"],"closed F01 immutable")
    old=previous["frontend_contract_states"]
    require(old["U01"]=="DOMAIN_LOCAL_PASS" and old["U02"] in {"NOT_STARTED","IN_PROGRESS","PARTIAL_LOCAL_PASS"},"U02 predecessor")
    require(all(old[k]=="NOT_STARTED" for k in old if k not in {"U01","U02"}),"U02 ordering")
    require(state["frontend_contract_states"]=={**old,"U02":"DOMAIN_LOCAL_PASS"},"U02 only closure")

def u02_closure(root,previous,state,baseline,hashes):
    require(previous is not None,"U02 missing predecessor")
    u02_transition(previous["state"],state)
    require(U02_REQUIRED<=hashes.keys(),"U02 proofs missing")
    proofs={}
    for p in U02_REQUIRED:
        data=git(root,"show",baseline+":"+p)
        require(digest(data)==hashes[p],"U02 proof not committed or changed")
        proofs[p]=json.loads(data)
    gate,gate_review,review,manifest,results=(proofs[x] for x in (U02_GATE,U02_GATE_REVIEW,U02_REVIEW,U02_MANIFEST,U02_RESULTS))
    require(gate.get("schema")==1 and gate.get("result")=="U02_LOCAL_GATE_PASS" and gate.get("journal_head")==previous["digest"]
        and gate.get("decision")=="D009" and gate.get("checked_manifest") is True and gate.get("checked_release") is True
        and gate.get("critical_local_defects")==0 and all(gate.get(k) is False for k in ("funds","main","production","external_certification")),"U02 gate invalid/stale")
    candidate=gate.get("technical_candidate")
    gate_candidate=gate.get("gate_candidate")
    require(all(isinstance(v,str) and GIT_SHA.fullmatch(v) for v in (candidate,gate_candidate)),"U02 candidate invalid")
    require(review.get("schema")==1 and review.get("reviewer")=="/root/revision_u02" and review.get("candidate_sha")==candidate
        and review.get("result")=="U02_LOCAL_GATE_PASS" and review.get("read_only") is True and review.get("external_certification") is False
        and review.get("critical_local_findings_remaining")==0,"U02 separate review invalid")
    require(gate_review.get("schema")==1 and gate_review.get("reviewer")=="/root/revision_u02_gate" and gate_review.get("candidate_sha")==gate_candidate
        and gate_review.get("result")=="U02_LOCAL_GATE_PASS" and gate_review.get("read_only") is True and gate_review.get("external_certification") is False,"U02 gate review invalid")
    for a,b in ((U02_BASE,candidate),(candidate,gate_candidate),(gate_candidate,baseline)):
        require(subprocess.run(["git","-C",str(root),"merge-base","--is-ancestor",a,b],capture_output=True).returncode==0,"U02 ancestor mismatch")
    require(set(git_text(root,"diff","--name-only",gate_candidate,baseline).splitlines())=={U02_GATE,U02_GATE_REVIEW},"U02 gate candidate modified after review")
    allowed={"scripts/projectctl.py","tests/test_u02_gate.py",U02_REVIEW,U02_MANIFEST,"evidence/f02-004/gate-governance-tests.txt","evidence/f02-004/gate-release-verify.txt","evidence/f02-004/gate-governance.txt"}
    require(set(git_text(root,"diff","--name-only",candidate,gate_candidate).splitlines())<=allowed,"U02 technical candidate changed after review")
    require(bool(manifest) and all(SHA.fullmatch(v) and digest(git(root,"show",candidate+":"+p))==v for p,v in manifest.items()),"U02 technical manifest invalid")
    require(manifest.keys()==set(git_text(root,"diff","--name-only",U02_BASE,candidate).splitlines()),"U02 manifest coverage incomplete")
    require(json.loads(git(root,"show",candidate+":"+U02_RESULTS))==results,"U02 results mismatch")
    require(results.get("actual_postgres_migrations")==20 and results.get("web_runtime_least_privilege")=="PASS"
        and results.get("hashed_handle_persistence_revocation")=="PASS" and results.get("dependency_locks_unchanged") is True
        and results.get("typescript_release")=="PASS" and results.get("rust_release")=="PASS" and results.get("clippy")=="PASS"
        and results.get("frontend_unit",0)>=19 and results.get("oidc_f01_affected_regression")==1
        and results.get("attempts",[])[-1]=={"attempt":"final","result":"PASS","browser_identity":6,"outage":1,"u01_regression":7}
        and all(results.get(k) is False for k in ("real_funds","production","external_certification")),"U02 acceptance evidence incomplete")
    require(not git_text(root,"diff","--name-only",U02_BASE,candidate,"--","Cargo.lock","apps/enterprise-web/package-lock.json","labs/oidc/package-lock.json"),"U02 dependency lock changed")

def ordinary_transition(previous, state):
    require(state["phase_states"]==previous["phase_states"],"phase mutation")
    if state["phase_states"]==F02_PHASES:
        require(state["contract_states"]==previous["contract_states"],"closed F01 immutable")
        for key, old in previous["frontend_contract_states"].items():
            new=state["frontend_contract_states"][key]
            require(old!="DOMAIN_LOCAL_PASS" or new==old,"closed frontend contract immutable")
            require(new!="DOMAIN_LOCAL_PASS" or new==old,"frontend closure requires separate admitted gate")

def verify_chain(root, projection=True, artifacts=True):
    directory=root/"memory/journal"
    paths=sorted(directory.glob("*.json"))
    require(paths, "empty journal")
    # A committed prefix cannot be deleted or rewritten in the working tree.
    committed=git_text(root,"ls-tree","-r","--name-only","HEAD","--","memory/journal").splitlines()
    for rel in committed:
        require((root/rel).is_file() and (root/rel).read_bytes()==git(root,"show","HEAD:"+rel),"committed journal prefix changed: "+rel)
    previous=None
    head=None
    for seq,path in enumerate(paths,1):
        require(path.name==f"{seq:08d}.json","journal sequence gap")
        event=read_json(path)
        require(set(event)=={"schema","sequence","previous","utc","actor","kind","reason","baseline","state","artifacts","digest"}, "event fields")
        stored=event["digest"]
        require(isinstance(stored,str) and SHA.fullmatch(stored), "bad event digest")
        body={k:v for k,v in event.items() if k!="digest"}
        require(digest(canonical(body))==stored, "event digest mismatch")
        require(event["schema"]==1 and event["sequence"]==seq and event["previous"]==previous,"journal link mismatch")
        require(event["kind"] in KINDS and (event["kind"]=="BOOTSTRAP")== (seq==1),"event kind")
        require(all(isinstance(event[k],str) and event[k].strip() for k in ("utc","actor","reason")), "event metadata")
        timestamp=dt.datetime.fromisoformat(event["utc"])
        require(timestamp.utcoffset()==dt.timedelta(0),"timestamp not UTC")
        require(isinstance(event["baseline"],str) and GIT_SHA.fullmatch(event["baseline"]),"invalid baseline")
        require(git_text(root,"rev-parse",event["baseline"]+"^{commit}")==event["baseline"],"baseline missing")
        validate_state(root,event["state"])
        require(isinstance(event["artifacts"],dict),"artifact map")
        if event["kind"]=="F01_CLOSE":
            closed_evidence(root,head,event["state"],event["baseline"],event["artifacts"])
        elif event["kind"]=="F02_OPEN":
            f02_admission(root,head,event["state"],event["baseline"],event["artifacts"])
        elif event["kind"]=="U01_CLOSE":
            u01_closure(root,head,event["state"],event["baseline"],event["artifacts"])
        elif event["kind"]=="U02_CLOSE":
            u02_closure(root,head,event["state"],event["baseline"],event["artifacts"])
        elif head is None:
            require(event["state"]["phase_states"]==OPEN_PHASES,"F01 bootstrap cannot close")
        else:
            ordinary_transition(head["state"],event["state"])
        for rel,expected in event["artifacts"].items():
            require(isinstance(expected,str) and SHA.fullmatch(expected),"invalid artifact digest")
            if artifacts:
                require(file_digest(safe_path(root,rel))==expected,"artifact mismatch: "+rel)
        previous=stored
        head=event
    if projection:
        require(read_json(root/"memory/ACTUAL.json")==head["state"],"ACTUAL projection drift")
    return head

def append_event(root, expected, actor, kind, reason, baseline, state, paths, bootstrap=False, recover=False, close=False, admit=False, u01=False, u02=False):
    require(isinstance(actor,str) and actor.strip() and len(actor)<=128,"invalid actor")
    require(isinstance(reason,str) and reason.strip() and len(reason)<=4096,"invalid reason")
    require(kind in KINDS and (kind=="BOOTSTRAP")==bootstrap and (kind=="F01_CLOSE")==close and (kind=="F02_OPEN")==admit and (kind=="U01_CLOSE")==u01 and (kind=="U02_CLOSE")==u02,"invalid kind")
    require(isinstance(baseline,str) and GIT_SHA.fullmatch(baseline),"invalid baseline")
    require(git_text(root,"rev-parse",baseline+"^{commit}")==baseline,"unknown baseline")
    validate_state(root,state)
    require(baseline==git_text(root,"rev-parse","HEAD"),"record must reference current Git HEAD")
    directory=root/"memory/journal"
    if bootstrap:
        require(state["phase_states"]==OPEN_PHASES,"F01 bootstrap cannot close")
        require(not list(directory.glob("*.json")),"journal already exists")
        require(expected is None,"unexpected initial head")
        sequence=1
    else:
        head=verify_chain(root,projection=not recover)
        require(expected==head["digest"],"stale writer")
        if not close and not admit and not u01 and not u02:
            ordinary_transition(head["state"],state)
        sequence=head["sequence"]+1
    require(isinstance(paths,list) and len(set(paths))==len(paths),"artifact paths")
    hashes={}
    for rel in paths:
        require(rel.startswith(("evidence/","memory/checkpoints/")),"artifact must be immutable evidence/checkpoint")
        hashes[rel]=file_digest(safe_path(root,rel))
    if kind not in {"RECOVERY"}:
        require(hashes,"evidence required")
    if close:
        closed_evidence(root,head,state,baseline,hashes)
    if admit:
        f02_admission(root,head,state,baseline,hashes)
    if u01:
        u01_closure(root,head,state,baseline,hashes)
    if u02:
        u02_closure(root,head,state,baseline,hashes)
    body={"schema":1,"sequence":sequence,"previous":expected,"utc":dt.datetime.now(dt.timezone.utc).isoformat(),"actor":actor,"kind":kind,"reason":reason,"baseline":baseline,"state":state,"artifacts":hashes}
    event={**body,"digest":digest(canonical(body))}
    target=directory/f"{sequence:08d}.json"
    require(not target.exists(),"event already exists")
    atomic_json(target,event)
    atomic_json(root/"memory/ACTUAL.json",state)
    return event

def snapshot(root):
    head=verify_chain(root)
    return {"head":head["digest"],"sequence":head["sequence"],"git_head":git_text(root,"rev-parse","HEAD"),"branch":git_text(root,"branch","--show-current"),"dirty":bool(git_text(root,"status","--porcelain")),"state":head["state"]}

def backup(root,dest):
    require(not git_text(root,"status","--porcelain"),"backup requires committed clean tree")
    head=verify_chain(root)
    verify_history(root)
    dest=dest.resolve()
    require(not dest.is_relative_to(root.resolve()),"backup outside repository required")
    dest.mkdir(parents=True,exist_ok=True,mode=0o700)
    commit=git_text(root,"rev-parse","HEAD")
    branch=git_text(root,"branch","--show-current")
    require(branch,"detached HEAD")
    bundle=dest/f"dda-{commit}.bundle"
    sidecar=bundle.with_suffix(".json")
    require(not bundle.exists() and not sidecar.exists(),"backup exists; preserve original")
    with tempfile.TemporaryDirectory(dir=dest,prefix=".bundle-") as stage:
        temporary=Path(stage)/"candidate.bundle"
        git(root,"bundle","create",str(temporary),"--all")
        git(root,"bundle","verify",str(temporary))
        sha=file_digest(temporary)
        os.replace(temporary,bundle)
    atomic_json(sidecar,{"sha256":sha,"commit":commit,"branch":branch,"journal_head":head["digest"]})
    return bundle

def verify_backup(root,bundle):
    meta=read_json(bundle.with_suffix(".json"))
    require(file_digest(bundle)==meta["sha256"],"bundle digest mismatch")
    with tempfile.TemporaryDirectory(prefix="dda-restore-",dir=root/"target") as tmp:
        clone=Path(tmp)/"repo"
        subprocess.run(["git","clone","--quiet","--branch",meta["branch"],str(bundle.resolve()),str(clone)],check=True)
        require(git_text(clone,"rev-parse","HEAD")==meta["commit"],"restored commit mismatch")
        git(clone,"fsck","--full")
        require(verify_chain(clone)["digest"]==meta["journal_head"],"restored journal mismatch")
        count=verify_history(clone)
    return {"restored_commit":meta["commit"],"journal_head":meta["journal_head"],"historical_artifacts":count,"result":"PASS_ISOLATED_RESTORE"}

def main():
    parser=argparse.ArgumentParser()
    sub=parser.add_subparsers(dest="cmd",required=True)
    sub.add_parser("verify")
    sub.add_parser("resume")
    record=sub.add_parser("record"); record.add_argument("--input",type=Path,required=True);record.add_argument("--expect",required=True)
    close=sub.add_parser("close-f01");close.add_argument("--input",type=Path,required=True);close.add_argument("--expect",required=True)
    admission=sub.add_parser("open-f02");admission.add_argument("--input",type=Path,required=True);admission.add_argument("--expect",required=True)
    u01=sub.add_parser("close-u01");u01.add_argument("--input",type=Path,required=True);u01.add_argument("--expect",required=True)
    u02=sub.add_parser("close-u02");u02.add_argument("--input",type=Path,required=True);u02.add_argument("--expect",required=True)
    recovery=sub.add_parser("recover-projection");recovery.add_argument("--expect",required=True)
    b=sub.add_parser("backup");b.add_argument("--destination",type=Path,required=True)
    v=sub.add_parser("verify-backup");v.add_argument("--bundle",type=Path,required=True)
    args=parser.parse_args()
    with lock(ROOT):
        if args.cmd=="verify":
            h=verify_chain(ROOT);print(json.dumps({"result":"PASS","head":h["digest"],"events":h["sequence"],"historical_artifacts":verify_history(ROOT)}))
        elif args.cmd=="resume":
            verify_history(ROOT);print(json.dumps(snapshot(ROOT),indent=2,ensure_ascii=False))
        elif args.cmd=="record":
            data=read_json(args.input)
            require(set(data)=={"actor","kind","reason","baseline","state","artifacts"},"record fields")
            require(data["kind"] in {"PROGRESS","BLOCKER","DECISION","HANDOFF"},"record kind forbidden")
            event=append_event(ROOT,args.expect,data["actor"],data["kind"],data["reason"],data["baseline"],data["state"],data["artifacts"])
            print(event["digest"])
        elif args.cmd=="close-f01":
            data=read_json(args.input)
            require(set(data)=={"actor","kind","reason","baseline","state","artifacts"} and data["kind"]=="F01_CLOSE","dedicated closure input")
            require(git_text(ROOT,"branch","--show-current")=="phase/f01-financial-backend","central branch required")
            require(not git_text(ROOT,"diff","--name-only") and not git_text(ROOT,"diff","--cached","--name-only"),"tracked changes before closure")
            changed=git_text(ROOT,"ls-files","--others","--exclude-standard").splitlines()
            require(set(changed)<=set(data["artifacts"]) and all(x.startswith("memory/checkpoints/") for x in changed),"unreviewed untracked changes")
            verify_history(ROOT)
            for line in safe_path(ROOT,"evidence/f01-015/release.sha256").read_text().splitlines():
                expected,path=line.split()
                require(SHA.fullmatch(expected) and file_digest(safe_path(ROOT,path))==expected,"release hash mismatch")
            from verify_f01_gate import evaluate
            gate=read_json(safe_path(ROOT,CLOSE_GATE))
            require(evaluate(ROOT,gate["technical_candidate"])==gate,"F01 live gate proof drift")
            event=append_event(ROOT,args.expect,data["actor"],data["kind"],data["reason"],data["baseline"],data["state"],data["artifacts"],close=True)
            print(event["digest"])
        elif args.cmd=="open-f02":
            data=read_json(args.input)
            require(set(data)=={"actor","kind","reason","baseline","state","artifacts"} and data["kind"]=="F02_OPEN","dedicated F02 admission input")
            require(git_text(ROOT,"branch","--show-current")=="phase/f02-enterprise-frontend","F02 central branch required")
            require(not git_text(ROOT,"diff","--name-only") and not git_text(ROOT,"diff","--cached","--name-only"),"tracked changes before admission")
            changed=git_text(ROOT,"ls-files","--others","--exclude-standard").splitlines()
            require(set(changed)<=set(data["artifacts"]) and all(x.startswith("memory/checkpoints/") for x in changed),"unreviewed untracked changes")
            verify_history(ROOT)
            from verify_f02_admission import evaluate
            gate=read_json(safe_path(ROOT,F02_GATE))
            require(evaluate(ROOT,gate["candidate_sha"])==gate,"F02 live admission proof drift")
            event=append_event(ROOT,args.expect,data["actor"],data["kind"],data["reason"],data["baseline"],data["state"],data["artifacts"],admit=True)
            print(event["digest"])
        elif args.cmd=="close-u01":
            data=read_json(args.input)
            require(set(data)=={"actor","kind","reason","baseline","state","artifacts"} and data["kind"]=="U01_CLOSE","dedicated U01 closure input")
            require(git_text(ROOT,"branch","--show-current")=="phase/f02-enterprise-frontend","F02 central branch required")
            require(not git_text(ROOT,"diff","--name-only") and not git_text(ROOT,"diff","--cached","--name-only"),"tracked changes before closure")
            changed=git_text(ROOT,"ls-files","--others","--exclude-standard").splitlines()
            require(set(changed)<=set(data["artifacts"]) and all(x.startswith("memory/checkpoints/") for x in changed),"unreviewed untracked changes")
            verify_history(ROOT)
            for line in safe_path(ROOT,"evidence/f02-002/release.sha256").read_text().splitlines():
                expected,path=line.split()
                require(SHA.fullmatch(expected) and file_digest(safe_path(ROOT,"apps/enterprise-web/"+path))==expected,"U01 release hash mismatch")
            event=append_event(ROOT,args.expect,data["actor"],data["kind"],data["reason"],data["baseline"],data["state"],data["artifacts"],u01=True)
            print(event["digest"])
        elif args.cmd=="close-u02":
            data=read_json(args.input)
            require(set(data)=={"actor","kind","reason","baseline","state","artifacts"} and data["kind"]=="U02_CLOSE","dedicated U02 closure input")
            require(git_text(ROOT,"branch","--show-current")=="phase/f02-enterprise-frontend","F02 central branch required")
            require(not git_text(ROOT,"diff","--name-only") and not git_text(ROOT,"diff","--cached","--name-only"),"tracked changes before closure")
            changed=git_text(ROOT,"ls-files","--others","--exclude-standard").splitlines()
            require(set(changed)<=set(data["artifacts"]) and all(x.startswith("memory/checkpoints/") for x in changed),"unreviewed untracked changes")
            verify_history(ROOT)
            for filename,prefix in (("evidence/f02-004/frontend-release.sha256","apps/enterprise-web/"),("evidence/f02-004/broker-release.sha256","")):
                for line in safe_path(ROOT,filename).read_text().splitlines():
                    expected,path=line.split()
                    require(SHA.fullmatch(expected) and file_digest(safe_path(ROOT,prefix+path))==expected,"U02 release hash mismatch")
            event=append_event(ROOT,args.expect,data["actor"],data["kind"],data["reason"],data["baseline"],data["state"],data["artifacts"],u02=True)
            print(event["digest"])
        elif args.cmd=="recover-projection":
            h=verify_chain(ROOT,projection=False);require(h["digest"]==args.expect,"stale recovery")
            verify_history(ROOT)
            p=ROOT/"memory/ACTUAL.json"
            preserved=ROOT/"target"/("projection-before-"+dt.datetime.now(dt.timezone.utc).strftime("%Y%m%d%H%M%S%f")+".bin")
            if p.exists(): preserved.write_bytes(p.read_bytes())
            event=append_event(ROOT,args.expect,"local-integrator","RECOVERY","Explicit projection recovery; original preserved in target if present",git_text(ROOT,"rev-parse","HEAD"),h["state"],[],recover=True)
            print(event["digest"])
        elif args.cmd=="backup":
            print(backup(ROOT,args.destination))
        else:
            print(json.dumps(verify_backup(ROOT,args.bundle)))
if __name__=="__main__":
    try: main()
    except (IntegrityError,ValueError,OSError,subprocess.SubprocessError,KeyError,TypeError) as exc:
        raise SystemExit("NO-GO: "+str(exc)) from exc

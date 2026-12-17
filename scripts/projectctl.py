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
KINDS = {"BOOTSTRAP", "PROGRESS", "BLOCKER", "DECISION", "HANDOFF", "RECOVERY"}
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
    require(state.get("schema_version") == 2, "state version")
    require(state["phase_states"] == {"F00":"LOCAL_CLOSED","F01":"IN_PROGRESS","F02":"BLOCKED","F03":"BLOCKED","F04":"BLOCKED"}, "phase transition not authorized by V3")
    require(state["active_phase"] == "F01", "active phase")
    contracts = {c["id"] for p in plan["phases"] if p["id"] == "F01" for c in p["contracts"]}
    actual = state.get("contract_states", {})
    require(set(actual) == contracts and set(actual.values()) <= STATUSES, "contract scope/status")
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
        for rel,expected in event["artifacts"].items():
            require(isinstance(expected,str) and SHA.fullmatch(expected),"invalid artifact digest")
            if artifacts:
                require(file_digest(safe_path(root,rel))==expected,"artifact mismatch: "+rel)
        previous=stored
        head=event
    if projection:
        require(read_json(root/"memory/ACTUAL.json")==head["state"],"ACTUAL projection drift")
    return head

def append_event(root, expected, actor, kind, reason, baseline, state, paths, bootstrap=False, recover=False):
    require(isinstance(actor,str) and actor.strip() and len(actor)<=128,"invalid actor")
    require(isinstance(reason,str) and reason.strip() and len(reason)<=4096,"invalid reason")
    require(kind in KINDS and (kind=="BOOTSTRAP")==bootstrap,"invalid kind")
    require(isinstance(baseline,str) and GIT_SHA.fullmatch(baseline),"invalid baseline")
    require(git_text(root,"rev-parse",baseline+"^{commit}")==baseline,"unknown baseline")
    validate_state(root,state)
    require(baseline==git_text(root,"rev-parse","HEAD"),"record must reference current Git HEAD")
    directory=root/"memory/journal"
    if bootstrap:
        require(not list(directory.glob("*.json")),"journal already exists")
        require(expected is None,"unexpected initial head")
        sequence=1
    else:
        head=verify_chain(root,projection=not recover)
        require(expected==head["digest"],"stale writer")
        require(state["phase_states"]==head["state"]["phase_states"],"phase mutation")
        sequence=head["sequence"]+1
    require(isinstance(paths,list) and len(set(paths))==len(paths),"artifact paths")
    hashes={}
    for rel in paths:
        require(rel.startswith(("evidence/","memory/checkpoints/")),"artifact must be immutable evidence/checkpoint")
        hashes[rel]=file_digest(safe_path(root,rel))
    if kind not in {"RECOVERY"}:
        require(hashes,"evidence required")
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

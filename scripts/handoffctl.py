#!/usr/bin/env python3
"""Validate an agent's bounded local worktree; never launches an agent or applies a patch."""
import argparse
import json
from pathlib import Path
import subprocess
from projectctl import ROOT, require, git, git_text, read_json, GIT_SHA, file_digest, safe_path, verify_chain, IntegrityError
FORBIDDEN={"governance","memory","prompts","evidence","scripts",".github",".git","AGENTS.md","CLAUDE.md","GEMINI.md","Cargo.toml","Cargo.lock","package.json","package-lock.json"}
def valid_relative(path):
    return isinstance(path,str) and bool(path) and not Path(path).is_absolute() and all(x not in {"..","."} for x in Path(path).parts) and "\x00" not in path
def in_scope(path,prefixes):
    return any(path==prefix or path.startswith(prefix+"/") for prefix in prefixes)
def paths_from_git(worktree,*args):
    return {p.decode("utf-8") for p in git(worktree,*args).split(b"\0") if p}
def check_scope(worktree,assignment):
    required={"task_id","contract_id","base_sha","allowed_paths","acceptance","commands"}
    require(set(assignment)==required,"assignment fields")
    require(isinstance(assignment["task_id"],str) and assignment["task_id"].strip(),"task id")
    require(assignment["contract_id"] in {f"B{i:02}" for i in range(1,20)},"contract id")
    base=assignment["base_sha"]
    require(isinstance(base,str) and GIT_SHA.fullmatch(base),"base sha")
    require(git_text(worktree,"rev-parse","HEAD")==base,"worker HEAD changed")
    prefixes=assignment["allowed_paths"]
    require(isinstance(prefixes,list) and prefixes and all(valid_relative(p) and Path(p).parts[0] not in FORBIDDEN for p in prefixes),"forbidden or invalid scope")
    require(isinstance(assignment["acceptance"],str) and assignment["acceptance"].strip(),"missing acceptance")
    require(isinstance(assignment["commands"],list) and assignment["commands"] and all(isinstance(x,str) and x.strip() for x in assignment["commands"]),"missing commands")
    require(not paths_from_git(worktree,"diff","--cached","--name-only","-z"),"worker staged files")
    require(not paths_from_git(worktree,"diff","--diff-filter=D","--name-only","-z","HEAD"),"worker deletion")
    paths=paths_from_git(worktree,"diff","--name-only","-z","HEAD") | paths_from_git(worktree,"ls-files","--others","--exclude-standard","-z")
    require(paths,"empty handoff")
    for path in paths:
        require(valid_relative(path) and Path(path).parts[0] not in FORBIDDEN and in_scope(path,prefixes),"out-of-scope path: "+path)
        safe_path(worktree,path)
    return {p:file_digest(worktree/p) for p in sorted(paths)}
def main():
    p=argparse.ArgumentParser();p.add_argument("--assignment",type=Path,required=True);p.add_argument("--worktree",type=Path,required=True);args=p.parse_args()
    verify_chain(ROOT)
    worktree=args.worktree.resolve()
    require(worktree!=ROOT and worktree.is_relative_to(ROOT/"target/worktrees"),"only designated local worktrees")
    require(git_text(worktree,"rev-parse","--path-format=absolute","--git-common-dir")==str((ROOT/".git").resolve()),"unrelated repository")
    a=read_json(args.assignment)
    require(a["base_sha"]==git_text(ROOT,"rev-parse","HEAD"),"integration base changed")
    result=check_scope(worktree,a)
    print(json.dumps({"task_id":a["task_id"],"contract_id":a["contract_id"],"base_sha":a["base_sha"],"files":result,"result":"SCOPE_PASS_ONLY","integration_tests":"PENDING"},indent=2))
if __name__=="__main__":
    try:main()
    except (IntegrityError,ValueError,OSError,subprocess.SubprocessError,KeyError,TypeError) as exc:raise SystemExit("NO-GO: "+str(exc)) from exc

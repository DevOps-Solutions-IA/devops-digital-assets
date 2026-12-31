#!/usr/bin/env python3
"""B18 reproducible local SBOM from locked archives and installed lab tools; no network."""
import argparse
import base64
import csv
import io
import hashlib
import importlib.metadata as metadata
import json
import os
from pathlib import Path
import tarfile
import tomllib
import urllib.parse

ROOT=Path(__file__).resolve().parents[1]
RUST=ROOT/"target/admission-f01-003/cargo-home/registry"
NODE=ROOT/"target/admission-f01-005"
components=[]
edges={}
def digest(path,kind="sha256"):
    h=hashlib.new(kind)
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1024*1024),b""):h.update(chunk)
    return h.hexdigest()
def archive_contents(archive,installed,strip):
    n=0
    expected_files=set()
    with tarfile.open(archive,"r:*") as tar:
        for item in tar:
            if not item.isfile():continue
            prefix,sep,rel=item.name.partition("/")
            assert sep and prefix==strip and rel and not Path(rel).is_absolute() and ".." not in Path(rel).parts
            dest=installed/rel
            assert dest.is_file() and not dest.is_symlink(),(archive.name,rel)
            with tar.extractfile(item) as f:
                expected=hashlib.file_digest(f,"sha256").hexdigest()
            assert digest(dest)==expected,(archive.name,rel)
            expected_files.add(rel)
            n+=1
    # Cargo adds its own extraction marker and checksum metadata; nested npm
    # packages are verified separately from the exact lock paths.
    actual_files={f.relative_to(installed).as_posix() for f in installed.rglob("*") if f.is_file() or f.is_symlink()}
    allowed={".cargo-ok",".cargo-checksum.json"} if strip!="package" else set()
    extra={f for f in actual_files-expected_files-allowed if strip!="package" or not f.startswith("node_modules/")}
    assert not extra,(archive.name,sorted(extra)[:5])
    return n
def add(ecosystem,name,version,license_name,ref,hashes,scope):
    purl="pkg:"+ecosystem+"/"+urllib.parse.quote(name,safe="/")+"@"+urllib.parse.quote(version,safe="")
    components.append({"type":"library","bom-ref":ref,"name":name,"version":version,"purl":purl,
        "hashes":hashes,"licenses":[{"license":{"name":license_name}}],"properties":[{"name":"dda:scope","value":scope}]})
    edges[ref]=[]
rust=[p for p in tomllib.load(open(ROOT/"Cargo.lock","rb"))["package"] if p.get("source")]
inventory=json.load(open(ROOT/"evidence/f02-011/dependency-inventory.json"))
assert isinstance(inventory,list)
licenses={}
for item in inventory:
    assert isinstance(item,dict)
    name,version,license_name=item.get("name"),item.get("version"),item.get("license")
    assert isinstance(name,str) and name and isinstance(version,str) and version
    assert isinstance(license_name,str) and license_name.strip(),(name,version)
    key=(name,version)
    assert key not in licenses,key
    licenses[key]=license_name
lock_keys={(p["name"],p["version"]) for p in rust}
assert len(lock_keys)==len(rust)
assert len(rust)==len(inventory)==139
assert lock_keys==set(licenses)
assert all((p["name"],p["version"]) in licenses and licenses[p["name"],p["version"]] for p in rust)
refs={(p["name"],p["version"]):f"cargo:{p['name']}@{p['version']}" for p in rust}
def cargo_ref(dep):
    parts=dep.split()
    matches=[ref for (name,v),ref in refs.items() if name==parts[0] and (len(parts)==1 or v==parts[1])]
    assert len(matches)==1,dep
    return matches[0]
files=0
for p in rust:
    name,v=p["name"],p["version"];stem=f"{name}-{v}"
    archive=list((RUST/"cache").glob(f"*/{stem}.crate"));assert len(archive)==1
    source=RUST/"src"/archive[0].parent.name/stem
    assert digest(archive[0])==p["checksum"]
    files+=archive_contents(archive[0],source,stem)
    ref=refs[name,v]
    license_name=licenses[name,v]
    assert isinstance(license_name,str) and license_name.strip(),(name,v)
    add("cargo",name,v,license_name,ref,[{"alg":"SHA-256","content":p["checksum"]}],"backend-lock")
    edges[ref]=sorted(cargo_ref(d) for d in p.get("dependencies",[]))
assert len(rust)==len(inventory)==139
assert {(p["name"],p["version"]) for p in rust}==set(licenses)
print("Rust lock archives and extracted files verified:",len(rust),files)
lock=json.load(open(ROOT/"labs/oidc/package-lock.json"))["packages"]
nodefiles=0
for path,p in lock.items():
    if not path:continue
    name=path.split("node_modules/")[-1]
    alg,b64=p["integrity"].split("-",1);assert alg=="sha512"
    h=base64.b64decode(b64).hex()
    archive=NODE/"npm-cache/_cacache/content-v2"/alg/h[:2]/h[2:4]/h[4:]
    assert digest(archive,alg)==h
    installed=NODE/path
    actual=json.load(open(installed/"package.json"))
    assert actual["name"]==name and actual["version"]==p["version"]
    nodefiles+=archive_contents(archive,installed,"package")
    add("npm",name,p["version"],p.get("license") or actual.get("license") or "not declared","npm:"+path,[{"alg":"SHA-512","content":h}],"local-oidc")
for path,p in lock.items():
    if not path:continue
    for name in p.get("dependencies",{}):
        ancestor=path
        while True:
            candidate=(ancestor+"/" if ancestor else "")+"node_modules/"+name
            if candidate in lock:
                edges["npm:"+path].append("npm:"+candidate);break
            if not ancestor:raise ValueError("unresolved npm dependency")
            ancestor=ancestor.rsplit("/node_modules/",1)[0] if "/node_modules/" in ancestor else ""
# Enumerate package dirs structurally (not arbitrary nested package.json files).
def installed_nodes(directory):
    result=set()
    for p in directory.iterdir():
        if p.name.startswith("."):continue
        members=list(p.iterdir()) if p.name.startswith("@") else [p]
        for m in members:
            assert m.is_dir() and not m.is_symlink() and (m/"package.json").is_file()
            result.add(m.relative_to(NODE).as_posix())
            if (m/"node_modules").is_dir():result.update(installed_nodes(m/"node_modules"))
    return result
assert installed_nodes(NODE/"node_modules")==set(lock)-{""}
assert len(lock)-1==40
print("OIDC lock archives and extracted files verified:",len(lock)-1,nodefiles)
# Run from the admitted isolated Python interpreter, never the host's tooling.
from pip._vendor.packaging.requirements import Requirement
from pip._vendor.packaging.utils import canonicalize_name
py={canonicalize_name(d.metadata["Name"]):d for d in metadata.distributions()}
wheels={}
for folder in (ROOT/"target/admission-f01-003/wheels",ROOT/"target/admission-f01-014/wheels"):
    import zipfile,email
    for path in folder.glob("*.whl"):
        with zipfile.ZipFile(path) as z:
            m=email.message_from_bytes(z.read(next(n for n in z.namelist() if n.endswith(".dist-info/METADATA"))))
        wheels[canonicalize_name(m["Name"]),m["Version"]]=path
wheel_proofs={p.split()[1]:p.split()[0] for p in (ROOT/"evidence/f01-003/wheel-sha256.txt").read_text().splitlines()}
wheel_proofs.update({p["filename"]:p["sha256"] for p in json.load(open(ROOT/"evidence/f01-014/new-tool-wheels.json"))})
pyfiles=0
wheel_files=0
installed_record_paths=set()
for name,d in sorted(py.items()):
    wheel=wheels[name,d.version];h=digest(wheel);assert wheel_proofs[wheel.name]==h
    ref=f"pypi:{name}@{d.version}"
    # Compare against the RECORD inside the hash-verified immutable wheel,
    # not merely the installed RECORD. Wheels in the admitted set use no
    # relocated .data members; reject any unexpected transformation.
    import zipfile
    with zipfile.ZipFile(wheel) as z:
        record=next(n for n in z.namelist() if n.endswith(".dist-info/RECORD"))
        for member,encoded,_ in csv.reader(io.StringIO(z.read(record).decode())):
            if not encoded:continue
            assert ".data/" not in member,(name,member)
            algo,b64=encoded.split("=",1)
            expected=base64.urlsafe_b64decode(b64+"="*((4-len(b64)%4)%4)).hex()
            assert hashlib.new(algo,z.read(member)).hexdigest()==expected
            path=d.locate_file(member)
            assert digest(path,algo)==expected,(name,member)
            wheel_files+=1
    for file in d.files or []:
        path=d.locate_file(file)
        installed_record_paths.add(path.resolve())
        if file.hash is None:continue
        expected=base64.urlsafe_b64decode(file.hash.value+"="*((4-len(file.hash.value)%4)%4)).hex()
        assert digest(path,file.hash.mode)==expected,(name,str(file))
        pyfiles+=1
    m=d.metadata
    lic=m.get("License-Expression") or next((x.rsplit(" :: ",1)[-1] for x in m.get_all("Classifier",[]) if x.startswith("License ::")),None) or (m.get("License") or "not declared").splitlines()[0]
    add("pypi",name,d.version,lic,ref,[{"alg":"SHA-256","content":h}],"isolated-test-tool-only")
    for req in d.requires or []:
        r=Requirement(req)
        if r.marker and not r.marker.evaluate({"extra":""}):continue
        dep=py[canonicalize_name(r.name)]
        assert r.specifier.contains(dep.version)
        edges[ref].append(f"pypi:{canonicalize_name(r.name)}@{dep.version}")
import sysconfig
site=Path(sysconfig.get_paths()["purelib"])
extras=[f.relative_to(site).as_posix() for f in site.rglob("*") if (f.is_file() or f.is_symlink()) and f.resolve() not in installed_record_paths and "__pycache__" not in f.parts]
assert not extras,extras[:10]
print("Python tool wheels, original wheel RECORD and installed RECORD verified:",len(py),wheel_files,pyfiles)
document={"bomFormat":"CycloneDX","specVersion":"1.6","version":1,
 "metadata":{"component":{"type":"application","name":"devops-digital-assets","version":"F01-B18","bom-ref":"dda"},
 "properties":[{"name":"dda:scope","value":"LAB_ONLY; Python tools not deployed; Rust and OIDC entire admitted locks"}]},
 "components":sorted(components,key=lambda x:x["bom-ref"]),
 "dependencies":[{"ref":k,"dependsOn":sorted(set(v))} for k,v in sorted(edges.items())]+[{"ref":"dda","dependsOn":sorted(edges)}]}
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument("--output",type=Path,default=ROOT/"evidence/f01-014/sbom.cdx.json")
args=parser.parse_args()
with args.output.open("w") as out:
    print(json.dumps(document,sort_keys=True),file=out)
print("PASS SBOM components:",len(components))

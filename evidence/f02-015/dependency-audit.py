from pathlib import Path
import json, urllib.request, hashlib, tomllib, subprocess, datetime

root = Path.cwd()
a = root / "evidence/f02-015"
m = json.loads(
    subprocess.check_output(
        ["cargo", "metadata", "--locked", "--offline", "--format-version", "1"],
        stderr=subprocess.DEVNULL,
    )
)
old = tomllib.loads(
    subprocess.check_output(
        ["git", "show", "a39d909c73bae2ae76c275c1f159e2f8bbacd387:Cargo.lock"]
    ).decode()
)["package"]
new = tomllib.loads(Path("Cargo.lock").read_text())["package"]
oldset = {(p["name"], p["version"], p.get("checksum")) for p in old}
newset = {(p["name"], p["version"], p.get("checksum")) for p in new}
removed = sorted(oldset - newset, key=str)
added = sorted(newset - oldset, key=str)
assert len(removed) == 0, removed
cache = root / "target/admission-f01-003/cargo-home/registry/cache"
items = []
for p in m["packages"]:
    if p["source"] is None:
        continue
    lock = next(
        x
        for x in new
        if x["name"] == p["name"] and x["version"] == p["version"] and x.get("source") == p["source"]
    )
    assert p["source"] == "registry+https://github.com/rust-lang/crates.io-index"
    file = next(cache.glob("*/" + p["name"] + "-" + p["version"] + ".crate"))
    assert hashlib.sha256(file.read_bytes()).hexdigest() == lock["checksum"]
    assert p["license"]
    items.append(
        {
            "name": p["name"],
            "version": p["version"],
            "license": p["license"],
            "repository": p["repository"],
            "registry_checksum_verified": True,
            "new": (p["name"], p["version"], lock["checksum"]) not in oldset,
        }
    )
(a / "dependency-inventory.json").write_text(json.dumps(items, indent=2, sort_keys=True) + "\n")
queries = [{"package": {"ecosystem": "crates.io", "name": p["name"]}, "version": p["version"]} for p in items]
req = urllib.request.Request(
    "https://api.osv.dev/v1/querybatch",
    data=json.dumps({"queries": queries}).encode(),
    headers={"Content-Type": "application/json"},
)
with urllib.request.urlopen(req, timeout=45) as r:
    res = json.load(r)
assert len(res["results"]) == len(items)
findings = [
    {"name": p["name"], "version": p["version"], "vulns": v.get("vulns", [])}
    for p, v in zip(items, res["results"])
    if v.get("vulns")
]
(a / "dependency-osv.json").write_text(
    json.dumps(
        {
            "observed_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "package_count": len(items),
            "findings": findings,
            "raw_results": res["results"],
        },
        indent=2,
        sort_keys=True,
    )
    + "\n"
)
print("packages", len(items), "new", len(added), "removed", len(removed), "findings", len(findings))
print(json.dumps(findings))
print("NEW LICENSES", sorted({p["license"] for p in items if p["new"]}))
print("NEW CRATES", [(p["name"], p["version"]) for p in items if p["new"]])
print("OLD COUNT", len(oldset), "NEW COUNT", len(newset))

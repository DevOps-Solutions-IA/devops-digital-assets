import json
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def load(p): return json.loads((root/p).read_text())
p=load("governance/PROJECT.json")
a=load("memory/ACTUAL.json")
assert p["environment"] == "LAB_ONLY" and p["production_authorized"] is False
assert p["visibility_policy"] == "private only"
assert p["phase_order"] == list(a["phase_states"])
assert a["decision"] == "NO_GO_REAL_FUNDS"
assert (root/a["last_checkpoint"]).is_file()
assert all(a["phase_states"][f] == "BLOCKED" for f in ("F02","F03","F04"))
assert "#9fff00" in (root/"packages/design-tokens/brand.css").read_text()
assert "#edeef5" in (root/"packages/design-tokens/brand.css").read_text()
print("PASS: laboratory gate, private policy, phase locks, checkpoint and corporate tokens")

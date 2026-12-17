from phasectl import load, validate, ROOT
p=load("governance/PROJECT.json")
a=load("memory/ACTUAL.json")
plan=load("governance/phase-contracts.json")
count=validate(p,plan,a)
assert p["visibility_policy"] in {"private only", "public permitted by owner; sanitized code and evidence only; no credentials or client data"}
assert set(load("governance/STACK.json")["frontend"]["locales"])=={"en","es"}
assert "#9fff00" in (ROOT/"packages/design-tokens/brand.css").read_text()
assert "#edeef5" in (ROOT/"packages/design-tokens/brand.css").read_text()
for name in ("MASTER-PROMPT.md","DESIGN-SYSTEM.md","ACCEPTANCE.md","CLI-RUNBOOK.md"):
    assert (ROOT/"governance"/name).is_file()
print(f"PASS: local gates, {count} contracts, ES/EN, brand, checkpoint; no external certification")

if p.get("governance_version")==3:
    from projectctl import verify_chain, verify_history
    head=verify_chain(ROOT)
    print(f"PASS: journal event {head['sequence']}; {verify_history(ROOT)} historical artifact seals")

# CLI runbook (provider-neutral)
cd /home/wundah/devops-digital-assets
python3 scripts/projectctl.py verify
python3 scripts/projectctl.py resume
python3 scripts/phasectl.py plan F01
python3 -m unittest discover -s tests -v
cargo fmt --check; cargo test --locked --offline; cargo clippy --locked --offline --all-targets -- -D warnings
For material progress prepare JSON input using prompts/RECORD-TEMPLATE.json; supply exact previous digest from resume; record only facts. python3 scripts/projectctl.py record --input /path/to/input.json --expect DIGEST. No phase closure through record. For projection drift: first preserve dirty file/diff, verify journal, then recover-projection --expect DIGEST. For backup: clean tree, projectctl backup --destination /path/outside/repo; verify-backup --bundle PATH. No restore over original tree. No push, deployment, provider funds, or edits outside project. Recovery and independent acceptance are distinct.

For delegated tasks, use handoffctl.py with an assignment file and designated worktree. Review and run the tests separately; no agent launch is automated.

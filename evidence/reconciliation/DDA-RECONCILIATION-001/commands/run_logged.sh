#!/usr/bin/env bash
# Capture command, stdout/stderr, exit code and SHA-256 of the log.
set -u
EVID=/home/wundah/devops-digital-assets/evidence/reconciliation/DDA-RECONCILIATION-001
name="$1"
shift
log="$EVID/logs/${name}.log"
meta="$EVID/commands/${name}.json"
start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
{
  echo "COMMAND: $*"
  echo "CWD: $(pwd)"
  echo "START_UTC: $start"
  echo "GIT_HEAD: $(git rev-parse HEAD 2>/dev/null || true)"
  echo "----- STDOUT/STDERR -----"
} > "$log"
set +e
"$@" >> "$log" 2>&1
rc=$?
set -e
end=$(date -u +%Y-%m-%dT%H:%M:%SZ)
{
  echo "----- END -----"
  echo "EXIT: $rc"
  echo "END_UTC: $end"
} >> "$log"
hash=$(sha256sum "$log" | awk '{print $1}')
python3 - "$meta" "$name" "$rc" "$start" "$end" "$hash" "$log" "$@" <<'PY'
import json,sys
meta,name,rc,start,end,digest,log,*cmd=sys.argv[1:]
open(meta,'w').write(json.dumps({
  "name": name,
  "command": cmd,
  "exit": int(rc),
  "start_utc": start,
  "end_utc": end,
  "log": log,
  "log_sha256": digest
}, indent=2)+"\n")
PY
echo "$name EXIT:$rc SHA256:$hash"
exit 0

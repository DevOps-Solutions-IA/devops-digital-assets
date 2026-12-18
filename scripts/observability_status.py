#!/usr/bin/env python3
"""Read-only operator snapshot of local gateway and PostgreSQL queues."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

def collect(socket, port):
    root=Path(__file__).resolve().parents[1]/"target"
    socket=Path(socket).resolve(strict=True)
    if root not in socket.parents or socket.name!="socket" or socket.parent.stat().st_mode&0o077:
        raise ValueError("private local lab required")
    alerts=[]
    gateway=None
    try:
        gateway=json.loads((socket.parent/"observability.json").read_text())
        if time.time()-gateway["heartbeat"]>3:alerts.append("GATEWAY_HEARTBEAT_STALE")
        if any(x["operation"]=="saturated" and x["count"] for x in gateway["counts"]):alerts.append("GATEWAY_SATURATION_OBSERVED")
        if any(x["stage"]=="http" and x["outcome"]=="error" and x["count"] for x in gateway["counts"]):alerts.append("HTTP_5XX_OBSERVED")
    except (OSError,ValueError,KeyError,TypeError):
        alerts.append("GATEWAY_TELEMETRY_UNAVAILABLE")
    queue=None
    try:
        p=subprocess.run(["/usr/lib/postgresql/18/bin/psql","-X","-w","-h",str(socket),"-p",str(port),"-U","lab_observer","-d","postgres","-At","-v","ON_ERROR_STOP=1","-c","SELECT observability.snapshot()"],capture_output=True,timeout=5,check=True,env={**os.environ,"PGOPTIONS":"-c statement_timeout=3000 -c lock_timeout=2000","PGCONNECT_TIMEOUT":"3"})
        queue=json.loads(p.stdout)
        for kind in ("orders","ledger"):
            if queue[kind]["failed_pending"]>0:alerts.append(kind.upper()+"_FAILED_PENDING")
            if queue[kind]["oldest_seconds"]>=60:alerts.append(kind.upper()+"_BACKLOG_AGE")
            if queue[kind]["pending"]>=100:alerts.append(kind.upper()+"_BACKLOG_DEPTH")
    except (OSError,subprocess.SubprocessError,ValueError,KeyError,TypeError):
        alerts.append("DATABASE_OBSERVABILITY_UNAVAILABLE")
    return {"mode":"LAB_ONLY","gateway":gateway,"queues":queue,"alerts":alerts}

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--socket",required=True)
    parser.add_argument("--port",type=int,required=True)
    args=parser.parse_args()
    result=collect(args.socket,args.port)
    print(json.dumps(result,sort_keys=True))
    raise SystemExit(2 if result["alerts"] else 0)

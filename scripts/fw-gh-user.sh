#!/bin/bash
set -eu
python3 - << 'PY'
import json, os, subprocess
helper = "/mnt/c/Program Files/Docker/Docker/resources/bin/docker-credential-desktop.exe"
if not os.path.exists(helper):
    raise SystemExit("helper missing")
proc = subprocess.run([helper, "get"], input=b"ghcr.io\n", capture_output=True)
if proc.returncode != 0:
    err = proc.stderr.decode(errors="replace")[:200]
    raise SystemExit(f"helper failed {proc.returncode} {err}")
doc = json.loads(proc.stdout)
print("username", doc.get("Username"))
print("secret-len", len(doc.get("Secret") or ""))
PY

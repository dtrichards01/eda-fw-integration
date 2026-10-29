#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
python3 - << 'PY'
import json, subprocess
K = ["kubectl", "--context", "admin@eda-compute-cluster", "-n", "clab-pan-d3l"]
for name in ("pan-inside", "pan-outside", "fg-inside", "fg-outside", "fg2-local", "fg2-remote"):
    raw = subprocess.check_output(K + ["get", "virtualnetwork.services.eda.nokia.com", name, "-o", "json"])
    d = json.loads(raw)
    ann = d["metadata"].get("annotations") or {}
    rv = ann.get("core.eda.nokia.com/running-version") or ""
    spec = d.get("spec") or {}
    print(name, "fail", ann.get("core.eda.nokia.com/failed-transaction"),
          "live routers", len(spec.get("routers") or []),
          "live irb", len(spec.get("irbInterfaces") or []),
          "live proto", "protocols" in spec,
          "running has irb", "irbInterfaces" in rv and '"irbInterfaces":[]' not in rv.replace(" ", ""))
PY
REMOTE

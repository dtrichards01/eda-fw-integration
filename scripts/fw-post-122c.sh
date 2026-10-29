#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
python3 - << 'PY'
import json, subprocess
K=["kubectl","--context","admin@eda-compute-cluster"]
def get(*args):
    return json.loads(subprocess.check_output(K+list(args), text=True))
fw=get("-n","clab-pan-d3l","get","firewall.firewall.eda.labs","palo-alto","-o","json")
ann=fw["metadata"].get("annotations") or {}
for k,v in ann.items():
    if "eda.nokia.com" in k:
        print("ann", k, "len", len(v or ""), "head", (v or "")[:80])
tx=get("-n","eda-system","get","transactionresult.core.eda.nokia.com","transaction-000004406","-o","json")
spec=tx.get("spec") or {}
print("result", spec.get("result"))
print("keys", sorted(spec))
for key in ("inputResources","outputResources","resources","changedResources"):
    rows=spec.get(key) or []
    if rows:
        print(key, [(r.get("gvk") or r.get("kind"), r.get("name")) for r in rows][:20])
PY
REMOTE

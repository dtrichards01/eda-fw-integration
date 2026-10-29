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
fws=get("-n","clab-pan-d3l","get","firewalls.firewall.eda.labs","-o","json")
for i in fws["items"]:
    ann=i["metadata"].get("annotations") or {}
    print("fw", i["metadata"]["name"],
          "rv", "yes" if ann.get("core.eda.nokia.com/running-version") not in (None,"","{}") else "empty",
          "fail", ann.get("core.eda.nokia.com/failed-transaction") or "-")
txs=get("-n","eda-system","get","transactionresults.core.eda.nokia.com","--sort-by=.metadata.creationTimestamp","-o","json")
items=txs["items"][-8:]
for t in items:
    spec=t.get("spec") or {}
    names=[r.get("name") for r in (spec.get("inputResources") or [])]
    errs=spec.get("applicationErrors") or []
    print("tx", t["metadata"]["name"], spec.get("result"), names, errs[:1])
PY
REMOTE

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
print("ann-keys", sorted(ann))
txs=get("-n","eda-system","get","transactionresults.core.eda.nokia.com","--sort-by=.metadata.creationTimestamp","-o","json")
for t in txs["items"][-25:]:
    spec=t.get("spec") or {}
    rows=[]
    for r in spec.get("inputResources") or []:
        gvk=r.get("gvk") or ""
        if "firewall.eda.labs" in gvk and "Report" not in gvk:
            rows.append(gvk.split("Kind=")[-1]+"/"+str(r.get("name")))
    if rows:
        print(t["metadata"]["name"], spec.get("result"), ",".join(rows))
PY
REMOTE

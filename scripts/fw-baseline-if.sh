#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- default ifs dcgw --"
$K -n clab-srl-leaf-spine-dcgw get defaultinterfaces.routing.eda.nokia.com | head -n 15
name=$($K -n clab-srl-leaf-spine-dcgw get defaultinterfaces.routing.eda.nokia.com -o name | head -n 1)
echo "sample $name"
$K -n clab-srl-leaf-spine-dcgw get "$name" -o yaml | awk 'NR<=100'
echo "-- explain defaultinterface.spec --"
$K explain defaultinterface.spec | head -n 45
echo "-- reconcile messages --"
$K -n clab-pan-d3l get firewalls.firewall.eda.labs,firewallinterfaces.firewall.eda.labs,virtualnetworks.services.eda.nokia.com,interfaces.interfaces.eda.nokia.com -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
for item in d.get("items",[]):
    st=item.get("status") or {}
    blob=json.dumps(st)
    if "reconcil" in blob.lower() or "mis-align" in blob.lower() or "misalign" in blob.lower() or "kubectl" in blob.lower():
        print(item["kind"], item["metadata"]["name"], blob[:400])
'
REMOTE

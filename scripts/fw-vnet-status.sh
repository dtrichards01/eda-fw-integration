#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K get virtualnetwork.services.eda.nokia.com fg-inside -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
st=d.get("status") or {}
print("status keys", ",".join(sorted(st)))
print(json.dumps(st, indent=2)[:2500])
'
echo "---- search children ----"
kubectl --context admin@eda-compute-cluster get bgppeers.protocols.eda.nokia.com,bgpgroups.protocols.eda.nokia.com,irbinterfaces.services.eda.nokia.com -A | awk "NR==1 || /fortigate|fg-inside|fg2-/"
REMOTE

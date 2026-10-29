#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- owners --"
$K -n clab-pan-d3l get bgppeers.protocols.eda.nokia.com,irbinterfaces.services.eda.nokia.com,bgpgroups.protocols.eda.nokia.com -o custom-columns=KIND:.kind,NAME:.metadata.name,OWN:.metadata.ownerReferences[*].kind,GEN:.metadata.generation
echo "-- fg-inside status --"
$K -n clab-pan-d3l get virtualnetwork.services.eda.nokia.com fg-inside -o jsonpath='{.status}' ; echo
echo "-- managers vnet --"
$K -n clab-pan-d3l get virtualnetwork.services.eda.nokia.com fg-inside -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
mans=[]
for m in d["metadata"].get("managedFields") or []:
    mans.append((m.get("manager"), m.get("operation"), m.get("time")))
print(mans)
print("has protocols", "protocols" in (d.get("spec") or {}))
'
echo "-- services pods --"
$K -n eda-system get pods | awk 'BEGIN{IGNORECASE=1} /service|config|ce-|npp|workflow|intent|app-firewall|fwstatus/{print}'
REMOTE

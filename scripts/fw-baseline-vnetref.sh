#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- deviation-like --"
$K api-resources | awk 'BEGIN{IGNORECASE=1} /deviat|transaction|workflow|intent|target|alarm/{print}'
echo "-- vnets with bgp --"
$K get virtualnetworks.services.eda.nokia.com -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,PEERS:.status.numBGPPeers,IRB:.status.numIRBInterfaces,STATE:.status.operationalState | awk 'NR==1 || $3+0>0' | head -n 30
echo "-- one bgp vnet name --"
$K get virtualnetworks.services.eda.nokia.com -A -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
for i in d["items"]:
    n=(i.get("status") or {}).get("numBGPPeers") or 0
    if n:
        print(i["metadata"]["namespace"], i["metadata"]["name"], n)
        break
'
REMOTE

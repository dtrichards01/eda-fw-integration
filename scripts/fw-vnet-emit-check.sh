#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
echo "-- children --"
$K get irbinterfaces.services.eda.nokia.com,bgppeers.protocols.eda.nokia.com,bgpgroups.protocols.eda.nokia.com
echo "-- fg-inside status --"
$K get virtualnetwork.services.eda.nokia.com fg-inside -o jsonpath='{.status}' | python3 -c 'import json,sys; d=json.load(sys.stdin); print(json.dumps({k:d.get(k) for k in ("operationalState","lastChange","conditions")}, indent=2)[:2000])'
echo
echo "-- events --"
$K get events --field-selector involvedObject.name=fg-inside --sort-by=.lastTimestamp | tail -n 20
REMOTE

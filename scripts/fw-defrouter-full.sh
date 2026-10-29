#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- full spine1 router --"
$K -n clab-pan-d3l get defaultrouter.routing.eda.nokia.com spine1 -o yaml
echo "-- search string --"
$K -n clab-pan-d3l get defaultrouters,defaultinterfaces,defaultbgppeers,defaultbgpgroups -o yaml | awk 'BEGIN{IGNORECASE=1} /FortiGate-2 attaches|defrouter-cfg/{print NR": "$0}'
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- policy kinds --"
$K api-resources | awk 'BEGIN{IGNORECASE=1} /policy/{print}'
echo "-- fg2 bridge vni --"
$K -n clab-pan-d3l get bridgedomains.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,VNI:.status.vni,EVI:.status.evi,STATE:.status.operationalState
echo "-- one policy --"
name=$($K -n clab-srl-leaf-spine-dcgw get policies.routingpolicies.eda.nokia.com,policy.routing.eda.nokia.com -o name 2>/dev/null | head -n 1 || true)
echo "name=$name"
if [ -n "$name" ]; then
  $K -n clab-srl-leaf-spine-dcgw get "$name" -o yaml | awk 'NR<=80'
fi
REMOTE

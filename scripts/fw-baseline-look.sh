#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- deviations --"
$K get deviations.core.eda.nokia.com -A 2>/dev/null | head -n 40 || true
echo "-- default kinds --"
$K api-resources | awk 'BEGIN{IGNORECASE=1} /default/{print}'
echo "-- deviations pan --"
$K -n clab-pan-d3l get deviations.core.eda.nokia.com 2>/dev/null | head -n 30 || true
echo "-- sample default peer --"
$K -n clab-srl-leaf-spine-dcgw get defaultbgppeer.protocols.eda.nokia.com dcgw-1-dcgw-3-bgp-peer -o yaml | awk 'NR<=120'
echo "-- sample default group --"
$K -n clab-srl-leaf-spine-dcgw get defaultbgpgroup.protocols.eda.nokia.com default-bgp-group-dc-1 -o yaml | awk 'NR<=80'
echo "-- sample default if --"
$K -n clab-srl-leaf-spine-dcgw get defaultinterfaces.services.eda.nokia.com | head -n 20
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- annotations fg-inside --"
$K -n clab-pan-d3l get virtualnetwork.services.eda.nokia.com fg-inside -o jsonpath='{.metadata.annotations}' ; echo
echo "-- annotations pan-inside --"
$K -n clab-pan-d3l get virtualnetwork.services.eda.nokia.com pan-inside -o jsonpath='{.metadata.annotations}' ; echo
echo "-- a dcgw vnet annotations --"
name=$($K -n clab-srl-leaf-spine-dcgw get virtualnetworks.services.eda.nokia.com -o name | head -n 1)
echo "$name"
$K -n clab-srl-leaf-spine-dcgw get "$name" -o jsonpath='{.metadata.annotations}' ; echo
echo "-- ce log hits --"
$K -n eda-system logs deploy/eda-ce --tail=400 | awk 'BEGIN{IGNORECASE=1} /mis-align|misalign|reconcil|fg-inside|pan-d3l/{print}' | tail -n 40
REMOTE

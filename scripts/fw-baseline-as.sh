#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- default routers pan --"
$K -n clab-pan-d3l get defaultrouters.routing.eda.nokia.com -o custom-columns=NAME:.metadata.name,NODE:.spec.node,AS:.spec.routerID,STATE:.status.operationalState
echo "-- explain ipv4 --"
$K explain defaultinterface.spec.ipv4Addresses
echo "-- spine local as --"
docker exec clab-pan-d3l-spine1 sr_cli -d "info from state network-instance default protocols bgp autonomous-system"
docker exec clab-pan-d3l-spine2 sr_cli -d "info from state network-instance default protocols bgp autonomous-system"
echo "-- asn pool --"
$K -n clab-pan-d3l get asn-pools,indexallocationpools,allocations -o name 2>/dev/null | head
$K api-resources | awk '/pool|allocation/{print}' | head -n 30
REMOTE

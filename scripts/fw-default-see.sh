#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- default routers all ns --"
$K get defaultrouters.routing.eda.nokia.com -A
echo "-- pan default if --"
$K -n clab-pan-d3l get defaultinterfaces.routing.eda.nokia.com -o wide
echo "-- pan default bgp --"
$K -n clab-pan-d3l get defaultbgpgroups.protocols.eda.nokia.com,defaultbgppeers.protocols.eda.nokia.com
echo "-- policies --"
$K -n clab-pan-d3l get policys.routingpolicies.eda.nokia.com
echo "-- one if --"
$K -n clab-pan-d3l get defaultinterface.routing.eda.nokia.com spine1-fortigate-2 -o yaml | awk 'NR<=80'
echo "-- one peer --"
$K -n clab-pan-d3l get defaultbgppeer.protocols.eda.nokia.com spine1-fortigate-2 -o yaml | awk 'NR<=90'
REMOTE

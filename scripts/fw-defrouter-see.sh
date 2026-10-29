#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "-- ann if --"
$K -n "$NS" get defaultinterface.routing.eda.nokia.com spine1-fortigate-2 -o jsonpath='{.metadata.annotations}{"\n"}{.status}{"\n"}'
echo
echo "-- ann peer --"
$K -n "$NS" get defaultbgppeer.protocols.eda.nokia.com spine1-fortigate-2 -o jsonpath='{.status}{"\n"}'
echo
echo "-- good cr ann sample --"
$K -n "$NS" get interfaces.interfaces.eda.nokia.com spine1-ethernet-1-3 -o jsonpath='{.metadata.annotations.core\.eda\.nokia\.com/running-version}{"\n"}{.status.operationalState}{"\n"}'
echo "-- spine bgp --"
docker exec clab-pan-d3l-spine1 sr_cli -d "show network-instance default protocols bgp neighbor" | awk '/^  1[12]\.|^Description|Session State|Peer AS|Local AS|Neighbor/'
REMOTE

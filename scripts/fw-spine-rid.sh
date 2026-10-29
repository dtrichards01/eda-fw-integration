#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
docker exec clab-pan-d3l-spine1 sr_cli -d "info from state network-instance default protocols bgp router-id"
docker exec clab-pan-d3l-spine2 sr_cli -d "info from state network-instance default protocols bgp router-id"
echo "-- peers --"
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get defaultinterfaces.routing.eda.nokia.com,defaultbgppeers.protocols.eda.nokia.com
REMOTE

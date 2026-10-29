#!/bin/bash
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'kubectl --context admin@eda-compute-cluster apply -f -' < "$ROOT/pan-d3l-fg2-underlay.yaml"
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- as --"
docker exec clab-pan-d3l-spine1 sr_cli -d "info from state network-instance default protocols bgp autonomous-system"
echo "-- established count --"
docker exec clab-pan-d3l-spine1 sr_cli -d "show network-instance default protocols bgp neighbor" | awk 'NR==1 || /established|connect|active|idle/'
REMOTE

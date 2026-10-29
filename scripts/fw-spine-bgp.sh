#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- spine1 bgp summary --"
docker exec clab-pan-d3l-spine1 sr_cli -d "show network-instance default protocols bgp summary"
echo "-- spine1 e1/3 --"
docker exec clab-pan-d3l-spine1 sr_cli -d "show interface ethernet-1/3"
echo "-- spine1 default subif --"
docker exec clab-pan-d3l-spine1 sr_cli -d "show network-instance default interfaces"
REMOTE

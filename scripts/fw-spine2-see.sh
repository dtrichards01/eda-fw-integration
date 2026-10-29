#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- spine1 peer 10.23.0.1 --"
docker exec clab-pan-d3l-spine1 sr_cli -d "show network-instance default protocols bgp neighbor 10.23.0.1" | awk '/Peer|Session|Local AS|Peer AS|State|Description|Group|EVPN|error|Last event/'
echo "-- spine2 e1/3 --"
docker exec clab-pan-d3l-spine2 sr_cli -d "show interface ethernet-1/3"
echo "-- spine2 summary line --"
docker exec clab-pan-d3l-spine2 sr_cli -d "show network-instance default protocols bgp summary" | awk '/Global AS|BGP identifier|Total UP|Configured peers/'
REMOTE

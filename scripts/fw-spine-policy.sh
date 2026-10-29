#!/bin/bash
# Read-only: compare what spine1 and spine2 accept from FortiGate 2.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
cli() { docker exec clab-pan-d3l-$1 sr_cli "$2" 2>&1 | grep -v -E '^\s*$' | head -${3:-25}; }
for pair in "spine1 10.23.0.1" "spine2 10.24.0.1"; do
  set -- $pair
  echo "=================== $1 neighbor $2"
  cli $1 "show network-instance default protocols bgp neighbor $2 received-routes ipv4" 20
  cli $1 "info from state network-instance default protocols bgp neighbor $2 afi-safi ipv4-unicast" 20
  cli $1 "show network-instance default protocols bgp routes ipv4 prefix 10.23.0.0/24 detail" 40
done
cli spine1 "show network-instance default route-table ipv4-unicast prefix 10.23.0.0/24" 15
cli spine1 "show interface ethernet-1/3" 15
REMOTE

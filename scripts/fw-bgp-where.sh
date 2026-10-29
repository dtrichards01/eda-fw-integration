#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
bgp() {
  local node=$1 ni=$2
  echo "==== $node $ni ===="
  docker exec "$node" sr_cli -d "show network-instance $ni protocols bgp neighbor" || true
}
for node in clab-pan-d3l-leaf1 clab-pan-d3l-leaf2; do
  bgp "$node" default
  bgp "$node" palo-alto
  bgp "$node" fortigate
done
for node in clab-pan-d3l-spine1 clab-pan-d3l-spine2; do
  echo "==== $node instances ===="
  docker exec "$node" sr_cli -d "show network-instance summary"
  bgp "$node" default
  bgp "$node" fortigate-2
done
REMOTE

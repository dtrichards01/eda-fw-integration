#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
for pair in "clab-pan-d3l-leaf2 palo-alto" "clab-pan-d3l-leaf2 fortigate"; do
  set -- $pair
  echo "==== $1 $2 ===="
  docker exec "$1" sr_cli -d "show network-instance $2 protocols bgp neighbor" | awk '/^\| (palo-alto|fortigate) /{print}'
done
echo "==== irb leaf1 ===="
docker exec clab-pan-d3l-leaf1 sr_cli -d "show interface irb0" | awk 'NR<=12'
echo "==== irb spine1 ===="
docker exec clab-pan-d3l-spine1 sr_cli -d "show interface irb*" | awk 'NR<=20'
REMOTE

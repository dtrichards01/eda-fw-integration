#!/bin/bash
# Read-only: inside-to-outside pings and traceroutes through Palo Alto and FortiGate 1, and the leaf zone routes.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
for pair in "leaf1 pan-inside-vrf" "leaf2 pan-outside-vrf"; do
  set -- $pair
  echo "== $1 $2 routes"
  docker exec clab-pan-d3l-$1 sr_cli "show network-instance $2 route-table ipv4-unicast summary" 2>&1 | grep -E "^\| [0-9]" | awk -F'|' '{print "  "$2"|"$4"|"$5"|"$7"|"$8}'
done
for t in "client1 10.31.2.10" "client2 10.31.1.10" "client3 10.21.2.10" "client4 10.21.1.10"; do
  set -- $t
  echo "== $1 -> $2"
  docker exec clab-pan-d3l-$1 ping -c 3 -W 1 "$2" 2>&1 | tail -2 | sed 's/^/  /'
  docker exec clab-pan-d3l-$1 traceroute -n -w 1 -q 1 -m 6 "$2" 2>&1 | tail -n +2 | sed 's/^/  /'
done
REMOTE

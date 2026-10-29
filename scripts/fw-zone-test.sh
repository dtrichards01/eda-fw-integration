#!/bin/bash
# Read-only: client addressing, VRF routes on the leaves, node labels, and inside-to-outside pings through each firewall.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
echo "== toponode labels"
$K get toponodes -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    print(" ",i["metadata"]["name"],i["metadata"].get("labels",{}))'
echo "== clients"
for c in client1 client2 client3 client4; do
  a=$(docker exec clab-pan-d3l-$c ip -4 -br addr 2>/dev/null | grep -v "^lo" | tr -s ' ' | tr '\n' ';')
  r=$(docker exec clab-pan-d3l-$c ip route 2>/dev/null | tr '\n' ';')
  echo "  $c: $a | $r"
done
for pair in "leaf1 palo-alto" "leaf2 palo-alto-out" "leaf1 fortigate" "leaf2 fortigate-out"; do
  set -- $pair
  echo "== $1 $2 route table"
  docker exec clab-pan-d3l-$1 sr_cli "show network-instance $2 route-table ipv4-unicast summary" 2>&1 | grep -E "^\| [0-9]" | awk -F'|' '{print "  "$2"|"$4"|"$5"|"$7"|"$8}'
done
ping_from() {
  echo "== ping $1 -> $2 ($3)"
  docker exec clab-pan-d3l-$1 ping -c 3 -W 1 "$3" 2>&1 | tail -2 | sed 's/^/  /'
}
ip_of() { docker exec clab-pan-d3l-$1 ip -4 -o addr 2>/dev/null | awk '$2 != "lo" && $2 != "eth0" {split($4,a,"/"); print a[1]; exit}'; }
C1=$(ip_of client1); C2=$(ip_of client2); C3=$(ip_of client3); C4=$(ip_of client4)
ping_from client1 client2 "$C2"
ping_from client3 client4 "$C4"
REMOTE

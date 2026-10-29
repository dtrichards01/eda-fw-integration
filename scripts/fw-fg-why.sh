#!/bin/bash
# Read-only: Firewall Interface states, collector FortiGate log lines, FortiGate 1 BGP neighbors and leaf fg VRF routes.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
$K -n clab-pan-d3l get firewallinterfaces -o custom-columns=NAME:.metadata.name,ADDR:.spec.address,STATE:.status.operationalState,MSG:.status.message 2>&1 | cut -c1-200
echo "== collector fortigate lines"
$K -n eda-system logs deploy/eda-fwstatus --since=15m 2>&1 | grep -iE "forti" | grep -iE "warn|err" | tail -6 | cut -c1-320
echo "== pushed record annotations"
$K -n clab-pan-d3l get firewalls -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    for k,v in (i["metadata"].get("annotations") or {}).items():
        if "push" in k or "managed" in k:
            print(i["metadata"]["name"], k, v[:900])'
for pair in "leaf1 fg-inside-vrf" "leaf2 fg-outside-vrf" "leaf1 pan-inside-vrf"; do
  set -- $pair
  echo "== $1 $2"
  docker exec clab-pan-d3l-$1 sr_cli "show network-instance $2 route-table ipv4-unicast summary" 2>&1 | grep -E "[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/" | tr -s ' ' | cut -c1-160 | head -10
  docker exec clab-pan-d3l-$1 sr_cli "show network-instance $2 protocols bgp neighbor" 2>&1 | grep -E "[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+" | tr -s ' ' | cut -c1-200 | head -4
done
REMOTE

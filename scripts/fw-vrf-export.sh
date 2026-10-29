#!/bin/bash
# Read-only: what the leaf firewall VRFs advertise to and receive from the firewalls, and the BGP policy config EDA applied.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
cli() { docker exec clab-pan-d3l-$1 sr_cli "$2" 2>&1; }
echo "== leaf1 palo-alto bgp config"
cli leaf1 "info network-instance palo-alto protocols bgp" | grep -vE "^\s*$" | head -60
echo "== leaf1 palo-alto neighbor 10.31.1.1 advertised"
cli leaf1 "show network-instance palo-alto protocols bgp neighbor 10.31.1.1 advertised-routes ipv4" | grep -E "^\| |[0-9]+\.[0-9]+\." | head -20
echo "== leaf1 palo-alto neighbor 10.31.1.1 received"
cli leaf1 "show network-instance palo-alto protocols bgp neighbor 10.31.1.1 received-routes ipv4" | grep -E "[0-9]+\.[0-9]+\." | head -20
echo "== leaf1 routing-policy names"
cli leaf1 "info routing-policy policy * statement *" | grep -E "policy |statement |protocol|prefix-set|policy-result|action" | head -40
REMOTE

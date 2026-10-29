#!/bin/bash
# Read-only: why the Palo Alto interfaces are Degraded.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
$K -n $NS get firewalls.firewall.eda.labs palo-alto -o jsonpath='health={.status.health} reason={.status.healthReason}{"\n"}'
for i in palo-alto-inside palo-alto-outside; do
  $K -n $NS get firewallinterfaces.firewall.eda.labs $i -o jsonpath="$i: {.status.observedAddress} zone={.status.zone} msg={.status.message}{\"\n\"}"
done
echo "== collector warnings for palo-alto"
$K -n eda-system logs deploy/eda-fwstatus --since=6m | grep -i palo | grep -i -E '"level":"(warn|error)"' | tail -6 | cut -c1-700
echo "== leaf ping to the Palo Alto addresses"
$K -n eda-system exec deploy/eda-toolbox -- edactl query '.namespace.node.srl.network-instance.protocols.bgp.neighbor fields [ session-state, last-event, last-state ] where ( .namespace.name = "clab-pan-d3l" and .namespace.node.srl.network-instance.name = "palo-alto" )' 2>&1 | head -4
REMOTE

#!/bin/bash
# Apply the FortiGate 2 Firewall Interfaces and report fabric, collector, and firewall state.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
F=firewall/examples/06-fortigate-2-underlay.yaml
sed -i 's/\r$//' "$ROOT/$F"
scp -i "$SSH" -o StrictHostKeyChecking=accept-new "$ROOT/$F" nokia@100.124.186.51:/tmp/06-fortigate-2-underlay.yaml
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K apply -f /tmp/06-fortigate-2-underlay.yaml
sleep 150
echo "== fabric objects"
$K get defaultinterfaces.routing.eda.nokia.com -o custom-columns=NAME:.metadata.name,IP:.spec.ipv4Addresses,STATE:.status.operationalState 2>&1
$K get defaultbgppeers.protocols.eda.nokia.com -o custom-columns=NAME:.metadata.name,PEER:.spec.peerIP,SESSION:.status.sessionState 2>&1
$K get policys.routingpolicies.eda.nokia.com 2>&1
echo "== last transactions"
$K get transactions.core.eda.nokia.com --sort-by=.metadata.creationTimestamp 2>/dev/null | tail -4
echo "== collector"
kubectl --context admin@eda-compute-cluster -n eda-system logs deploy/eda-fwstatus --since=170s | grep -E '"level":"(warn|error)"' | tail -8
$K get firewallreport fortigate-2 -o jsonpath='bgp={.spec.bgp}{"\n"}'
$K get firewallreport fortigate-2 -o jsonpath='{range .spec.interfaces[*]}{.name} {.operationalState} services={.services}{"\n"}{end}'
$K get firewall fortigate-2 -o jsonpath='pushed={.metadata.annotations.firewall\.eda\.labs/vendor-pushed}{"\n"}'
echo "== spine1 bgp"
docker exec clab-pan-d3l-spine1 sr_cli -d "show network-instance default protocols bgp neighbor" < /dev/null 2>&1 | grep -E "10\.2[34]\.0\.1|Peer" | head -6
REMOTE

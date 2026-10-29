#!/bin/bash
# Read-only: FortiGate 1 VNET BGP peers and firewall health reasons.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
q() { $K -n eda-system exec deploy/eda-toolbox -- edactl query "$1" 2>&1 | head -30; }
echo "== fg-inside status"
$K -n $NS get virtualnetwork fg-inside -o json | python3 -c 'import json,sys; s=json.load(sys.stdin).get("status",{}); print(json.dumps(s)[:1500])'
echo "== leaf BGP neighbors in fg-* / pan-* network instances"
q '.namespace.node.srl.network-instance.protocols.bgp.neighbor fields [ peer-as, session-state, last-event ] where ( .namespace.name = "clab-pan-d3l" )'
echo "== firewall health"
q '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall fields [ name, status.health, status.healthReason ]'
echo "== leaf e1-5 subinterfaces"
q '.namespace.node.srl.interface.subinterface fields [ ipv4.address.ip-prefix, oper-state ] where ( .namespace.node.srl.interface.name = "ethernet-1/5" )'
REMOTE

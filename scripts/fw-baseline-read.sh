#!/bin/bash
# Read-only: FortiGate 1 interfaces, their fabric side, and clients 5 and 6.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
TB="$K -n eda-system exec deploy/eda-toolbox -- timeout 20 edactl -n $NS query -o json"
echo "== firewall interfaces"
$K -n $NS get firewallinterfaces -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,PORT:.spec.name,ZONE:.spec.zone,CFG:.spec.configureFirewall,ADDR:.spec.address,NODE:.spec.attachment.node,IF:.spec.attachment.interface,VNET:.spec.attachment.virtualNetwork,BGP:.spec.bgp
echo "== virtual networks"
$K -n $NS get virtualnetworks -o name
echo "== leaf BGP neighbors in 10.21/10.22"
$TB '.namespace.node.srl.network-instance.protocols.bgp.neighbor fields [ peer-address, peer-as, session-state ]' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    if r["peer-address"].startswith(("10.21.","10.22.")):
        print(r[".namespace.node.name"], r[".namespace.node.srl.network-instance.name"], r["peer-address"], r.get("peer-as"), r.get("session-state"))
'
echo "== leaf interfaces 10.21/10.22"
$TB '.namespace.node.srl.network-instance.interface fields [ name ]' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    if "ethernet-1/5" in r["name"]:
        print(r[".namespace.node.name"], r[".namespace.node.srl.network-instance.name"], r["name"])
'
echo "== clients 5 and 6"
for c in client5 client6; do
  echo "-- $c"
  docker exec clab-pan-d3l-$c ip -4 -o addr show dev eth1
  docker exec clab-pan-d3l-$c ip route
done
REMOTE

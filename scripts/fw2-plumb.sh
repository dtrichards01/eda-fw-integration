#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
echo "-- firewall interfaces --"
$K get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,NIC:.spec.name,SIDE:.spec.side,ZONE:.spec.zone,NODE:.spec.attachment.node,IF:.spec.attachment.interface,VNET:.spec.attachment.virtualNetwork,BGP:.spec.bgp.mode,VNI:.spec.advanced.vni,STATE:.status.operationalState
echo "-- selected fabric interfaces --"
$K get interfaces.interfaces.eda.nokia.com spine1-ethernet-1-3 spine2-ethernet-1-3 leaf1-ethernet-1-7 leaf2-ethernet-1-7 -o jsonpath='{range .items[*]}{.metadata.name}{" encap="}{.spec.encapType}{" labels="}{.metadata.labels}{"\n"}{end}'
echo
echo "-- cables --"
for n in clab-pan-d3l-spine1 clab-pan-d3l-spine2 clab-pan-d3l-leaf1 clab-pan-d3l-leaf2; do
  echo "== $n =="
  docker exec "$n" ip -br link | awk '/e1-3@|e1-7@/'
done
REMOTE

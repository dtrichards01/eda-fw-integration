#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- firewalls --"
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get firewalls.firewall.eda.labs -o custom-columns=NAME:.metadata.name,VENDOR:.spec.vendor,URL:.spec.management.url,UNDERLAY:.spec.peering.underlay
echo "-- firewall yaml names --"
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get firewalls.firewall.eda.labs -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
echo "-- interfaces --"
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,NIC:.spec.name,SIDE:.spec.side,TENANT:.spec.tenant,ADDR:.spec.address,NODE:.spec.attachment.node,IF:.spec.attachment.interface,VNET:.spec.attachment.virtualNetwork,ENCAP:.spec.attachment.encapType,VLAN:.spec.attachment.vlanID,BGP:.spec.bgp.mode,VNI:.spec.advanced.vni
echo "-- fabric if --"
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get interfaces.interfaces.eda.nokia.com -o custom-columns=NAME:.metadata.name,NODE:.spec.members[0].node,IF:.spec.members[0].interface,ENCAP:.spec.encapType,VLAN:.spec.vlanID,VNET:.metadata.labels.eda\.nokia\.com/vnet
echo "-- vnets --"
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get virtualnetworks.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState
REMOTE

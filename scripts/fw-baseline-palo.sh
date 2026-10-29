#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n clab-pan-d3l get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec}' ; echo
echo "-- ifs --"
$K -n clab-pan-d3l get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,NIC:.spec.name,ATT:.spec.attachment.node,VNET:.spec.attachment.virtualNetwork,BGP:.spec.bgp.mode
REMOTE

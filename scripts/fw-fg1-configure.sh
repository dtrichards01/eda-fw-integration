#!/bin/bash
# Turn on Configure Firewall for fortigate-inside, wait two polls, show the result.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
$K -n $NS patch firewallinterface fortigate-inside --type=merge -p '{"spec":{"configureFirewall":true}}'
sleep 130
$K -n eda-system logs deploy/eda-fwstatus --since=150s | grep -E '"level":"(warn|error)"' | tail -10 || true
$K -n $NS get firewallinterface fortigate-inside -o jsonpath='pushed={.metadata.annotations.firewall\.eda\.labs/vendor-pushed}{"\n"}finalizers={.metadata.finalizers}{"\n"}'
$K -n $NS get firewallreport fortigate -o jsonpath='{.spec.bgp}{"\n"}'
REMOTE

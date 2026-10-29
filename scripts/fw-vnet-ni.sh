#!/bin/bash
# Read-only: network-instance state on both leaves for the firewall VNETs, and the interfaces each holds.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
for leaf in leaf1 leaf2; do
  echo "=================== $leaf"
  docker exec clab-pan-d3l-$leaf sr_cli "show network-instance summary" 2>&1 | grep -Ei "name|pan|fg|palo|forti|---"
  for ni in $(docker exec clab-pan-d3l-$leaf sr_cli "show network-instance summary" 2>/dev/null | grep -oE "(pan-[a-z]+|fg-[a-z]+|palo-alto[a-z-]*|fortigate[a-z-]*)" | sort -u); do
    echo "--- $leaf $ni"
    docker exec clab-pan-d3l-$leaf sr_cli "info from state network-instance $ni oper-state" 2>&1 | grep -E "oper" 
    docker exec clab-pan-d3l-$leaf sr_cli "info from state network-instance $ni oper-down-reason" 2>&1 | grep -E "reason" || true
    docker exec clab-pan-d3l-$leaf sr_cli "info from state network-instance $ni interface * oper-state" 2>&1 | grep -E "interface|oper" | paste - - 2>/dev/null || true
  done
done
echo "=================== EDA view of VNET router and IRB state"
$K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n $NS query -o json '.namespace.resources.cr-status.services_eda_nokia_com.v2.virtualnetworks' 2>&1 | head -c 1500; echo
REMOTE

#!/bin/bash
# Apply pan-d3l-vnets.yaml (user approved 2026-10-07) and align the FortiGate 1
# Firewall Interfaces with the untagged leaf side.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' "$ROOT/pan-d3l-vnets.yaml"
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
scp -i "$SSH" -o StrictHostKeyChecking=accept-new "$ROOT/pan-d3l-vnets.yaml" nokia@100.124.186.51:/tmp/
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
$K apply -f /tmp/pan-d3l-vnets.yaml
rm -f /tmp/pan-d3l-vnets.yaml
for fi in fortigate-inside fortigate-outside; do
  $K -n $NS patch firewallinterface $fi --type=json -p '[{"op":"replace","path":"/spec/attachment/encapType","value":"Null"},{"op":"remove","path":"/spec/attachment/vlanID"}]'
done
sleep 60
echo "== virtual networks"
$K -n $NS get virtualnetworks -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState,HEALTH:.status.health 2>/dev/null || $K -n $NS get virtualnetworks
echo "== bridge domains"
$K -n $NS get bridgedomains -o custom-columns=NAME:.metadata.name,VNI:.status.vni,EVI:.status.evi,STATE:.status.operationalState
REMOTE

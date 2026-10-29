#!/bin/bash
# Leaf e1-5 to FortiGate 1 is untagged, so the Interface encap is Null.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
for i in leaf1-ethernet-1-5 leaf2-ethernet-1-5; do
  $K -n $NS patch interfaces.interfaces.eda.nokia.com $i --type=merge -p '{"spec":{"encapType":"null"}}' 2>&1 || \
  $K -n $NS patch interfaces.interfaces.eda.nokia.com $i --type=merge -p '{"spec":{"encapType":"Null"}}'
done
$K -n $NS get interfaces.interfaces.eda.nokia.com leaf1-ethernet-1-3 -o jsonpath='reference encap={.spec.encapType}{"\n"}'
sleep 45
echo "== recent transactions"
$K -n eda-system exec deploy/eda-toolbox -- edactl transaction 2>&1 | tail -4
echo "== virtual networks"
$K -n $NS get virtualnetworks -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState
$K -n $NS get bridgedomains -o custom-columns=NAME:.metadata.name,VNI:.status.vni,STATE:.status.operationalState
REMOTE

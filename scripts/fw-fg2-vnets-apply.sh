#!/bin/bash
# Create the FortiGate 2 client networks and report the allocated VNI and EVI.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
sed -i 's/\r$//' "$ROOT/pan-d3l-fg2-vnets.yaml"
scp -i "$SSH" -o StrictHostKeyChecking=accept-new "$ROOT/pan-d3l-fg2-vnets.yaml" nokia@100.124.186.51:/tmp/pan-d3l-fg2-vnets.yaml
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
echo "== edge port labels"
for n in leaf1-ethernet-1-7 leaf2-ethernet-1-7; do
  $K get interface.interfaces.eda.nokia.com $n -o jsonpath='{.metadata.name} vnet={.metadata.labels.eda\.nokia\.com/vnet}{"\n"}'
done
$K apply -f /tmp/pan-d3l-fg2-vnets.yaml
for i in $(seq 1 18); do
  n=$($K get bridgedomains.services.eda.nokia.com -o jsonpath='{range .items[*]}{.status.vni}{"\n"}{end}' 2>/dev/null | grep -c . || true)
  [ "$n" -ge 2 ] && break
  sleep 10
done
$K get bridgedomains.services.eda.nokia.com -L services.eda.nokia.com/virtualnetwork \
  -o custom-columns=NAME:.metadata.name,VNI:.status.vni,EVI:.status.evi,RT:.status.exportTarget,STATE:.status.operationalState
$K get virtualnetworks.services.eda.nokia.com
REMOTE

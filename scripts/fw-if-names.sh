#!/bin/bash
# Point FortiGate 1 interface names at the NICs the collector can see.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
KS="kubectl --context admin@eda-compute-cluster -n eda-system"
echo "-- before --"
$K get firewallinterfaces.firewall.eda.labs fortigate-inside fortigate-outside -o custom-columns=NAME:.metadata.name,NIC:.spec.name,STATE:.status.operationalState,MSG:.status.message
$K patch firewallinterface.firewall.eda.labs fortigate-inside --type merge -p '{"spec":{"name":"port2"}}'
$K patch firewallinterface.firewall.eda.labs fortigate-outside --type merge -p '{"spec":{"name":"port3"}}'
pod=$($KS get pods -o name | awk '/fwstatus/{print; exit}')
echo "restart $pod"
$KS delete "$pod" --wait=false
echo "-- wait for collector --"
for _ in 1 2 3 4 5 6 7 8; do
  sleep 10
  state=$($K get firewallinterface.firewall.eda.labs fortigate-inside -o jsonpath='{.status.operationalState}')
  echo "inside $state"
  if [ "$state" = "Up" ]; then
    break
  fi
done
echo "-- after --"
$K get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,NIC:.spec.name,SIDE:.spec.side,ADDR:.spec.address,STATE:.status.operationalState,SEEN:.status.observedAddress,MSG:.status.message
REMOTE

#!/bin/bash
# Recreate the two Palo Alto Firewall Interfaces from examples/03-interfaces.yaml
# after checking the leaf ports, then watch the collector and leaf BGP.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
python3 - "$ROOT/firewall/examples/03-interfaces.yaml" > /tmp/pan-ifaces.yaml << 'PY'
import sys, yaml
docs = [d for d in yaml.safe_load_all(open(sys.argv[1])) if d]
pan = [d for d in docs if d["spec"]["firewall"] == "palo-alto"]
assert [d["metadata"]["name"] for d in pan] == ["palo-alto-inside", "palo-alto-outside"]
print(yaml.safe_dump_all(pan, sort_keys=False))
PY
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH" /tmp/pan-ifaces.yaml' EXIT
scp -q -i "$SSH" -o StrictHostKeyChecking=accept-new /tmp/pan-ifaces.yaml nokia@100.124.186.51:/tmp/pan-ifaces.yaml
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "== leaf ports"
for i in leaf1-ethernet-1-4 leaf2-ethernet-1-4; do
  $K -n $NS get interfaces.interfaces.eda.nokia.com $i -o jsonpath="$i encap={.spec.encapType} vnet={.metadata.labels.eda\.nokia\.com/vnet}{\"\n\"}"
done
v1=$($K -n $NS get interfaces.interfaces.eda.nokia.com leaf1-ethernet-1-4 -o jsonpath='{.metadata.labels.eda\.nokia\.com/vnet}')
v2=$($K -n $NS get interfaces.interfaces.eda.nokia.com leaf2-ethernet-1-4 -o jsonpath='{.metadata.labels.eda\.nokia\.com/vnet}')
if [ "$v1" != pan-inside ] || [ "$v2" != pan-outside ]; then
  echo "leaf port labels are not pan-inside/pan-outside; not applying"
  exit 1
fi
$K apply -f /tmp/pan-ifaces.yaml
rm -f /tmp/pan-ifaces.yaml
echo "waiting two collector polls"
sleep 150
$K -n eda-system logs deploy/eda-fwstatus --since=3m | grep -i -E "palo-alto" | grep -i -E "warn|error|firewall\"" | tail -6 | cut -c1-400
echo "== firewall interfaces"
$K -n $NS get firewallinterfaces.firewall.eda.labs
echo "== leaf BGP to Palo Alto"
$K -n eda-system exec deploy/eda-toolbox -- edactl query '.namespace.node.srl.network-instance.protocols.bgp.neighbor fields [ peer-as, session-state ] where ( .namespace.name = "clab-pan-d3l" and .namespace.node.srl.network-instance.name = "palo-alto" or .namespace.node.srl.network-instance.name = "palo-alto-out" )' 2>&1 | head -8
$K -n $NS get virtualnetworks pan-inside pan-outside -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState
REMOTE

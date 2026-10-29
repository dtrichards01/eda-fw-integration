#!/bin/bash
# Finish the rebuild after the fabric Interface rejected spec.vlanID.
# VLAN 21 and 22 live on the virtual network. The interface encap is Dot1q.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed -i 's/\r$//' "$ROOT/pan-d3l-interfaces.yaml" "$ROOT/scripts/fw-rebuild-api.py"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/pan-d3l-interfaces.yaml" \
  "$ROOT/scripts/fw-rebuild-api.py" \
  nokia@100.124.186.51:/tmp/
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K apply -f /tmp/pan-d3l-interfaces.yaml
$K patch router.services.eda.nokia.com fortigate --type json -p '[{"op":"replace","path":"/spec/type","value":"Simple"}]' || echo "router-type-skipped"
$K patch router.services.eda.nokia.com fortigate --type json -p '[{"op":"remove","path":"/spec/eviPool"}]' || echo "evi-already-gone"
$K patch firewall.firewall.eda.labs fortigate --type json -p '[{"op":"remove","path":"/spec/peering/underlay"}]' || echo "underlay-already-gone"
$K patch firewallinterface.firewall.eda.labs fortigate-inside --type json -p '[{"op":"remove","path":"/spec/advanced"}]' || echo "inside-advanced-gone"
$K patch firewallinterface.firewall.eda.labs fortigate-outside --type json -p '[{"op":"remove","path":"/spec/advanced"}]' || echo "outside-advanced-gone"
$K delete interface.interfaces.eda.nokia.com leaf1-ethernet-1-8 leaf2-ethernet-1-8 --ignore-not-found
$K delete virtualnetwork.services.eda.nokia.com fg2-inside fg2-outside --ignore-not-found
$K delete bgpgroup.protocols.eda.nokia.com fortigate-ibgp --ignore-not-found
echo "-- firewall interfaces --"
$K get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,NIC:.spec.name,SIDE:.spec.side,ZONE:.spec.zone,NODE:.spec.attachment.node,IF:.spec.attachment.interface,VNET:.spec.attachment.virtualNetwork,ENCAP:.spec.attachment.encapType,VLAN:.spec.attachment.vlanID,BGP:.spec.bgp.mode,VNI:.spec.advanced.vni
echo "-- fabric encap --"
$K get interfaces.interfaces.eda.nokia.com leaf1-ethernet-1-5 leaf2-ethernet-1-5 spine1-ethernet-1-3 spine2-ethernet-1-3 -o custom-columns=NAME:.metadata.name,ENCAP:.spec.encapType,VNET:.metadata.labels.eda\.nokia\.com/vnet
echo "-- routers --"
$K get routers.services.eda.nokia.com fortigate fortigate-2 -o custom-columns=NAME:.metadata.name,TYPE:.spec.type,EVI:.spec.eviPool,SEL:.spec.nodeSelectors
if command -v python3 >/dev/null 2>&1; then
  export FG_USER=$($K get secret fortigate-admin -o go-template='{{index .data "username"}}' | base64 -d | tr -d '\n')
  export FG_PASS=$($K get secret fortigate-admin -o go-template='{{index .data "password"}}' | base64 -d | tr -d '\n')
  python3 /tmp/fw-rebuild-api.py || echo "api-failed"
  unset FG_USER FG_PASS
else
  echo "no-python3"
fi
echo "-- wait for fabric --"
sleep 25
echo "-- pings --"
docker exec clab-pan-d3l-client1 ping -c 2 -W 2 10.31.2.2 || true
docker exec clab-pan-d3l-client3 ping -c 2 -W 2 10.22.0.2 || true
docker exec clab-pan-d3l-client5 ping -c 2 -W 2 10.23.0.1 || true
docker exec clab-pan-d3l-client6 ping -c 2 -W 2 10.24.0.1 || true
echo "-- vnets --"
$K get virtualnetworks.services.eda.nokia.com
REMOTE

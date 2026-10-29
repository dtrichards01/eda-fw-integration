#!/bin/bash
# Rebuild FortiGate 1 as leaf VLAN PE/CE and FortiGate 2 as spine EVPN.
# Does not redeploy containerlab and does not restart either FortiGate.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed -i 's/\r$//' \
  "$ROOT/start-fw-vms.sh" \
  "$ROOT/pan-d3l-fw.yaml" \
  "$ROOT/pan-d3l-fg2.yaml" \
  "$ROOT/pan-d3l-interfaces.yaml" \
  "$ROOT/pan-d3l-vnets.yaml" \
  "$ROOT/pan-d3l-peering.yaml" \
  "$ROOT/scripts/fw-rebuild-api.py"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/start-fw-vms.sh" \
  "$ROOT/pan-d3l-fw.yaml" \
  "$ROOT/pan-d3l-fg2.yaml" \
  "$ROOT/pan-d3l-interfaces.yaml" \
  "$ROOT/pan-d3l-vnets.yaml" \
  "$ROOT/pan-d3l-peering.yaml" \
  "$ROOT/scripts/fw-rebuild-api.py" \
  nokia@100.124.186.51:/tmp/
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
host() {
  docker run --rm --privileged --pid=host --net=host --entrypoint chroot \
    ghcr.io/hellt/network-multitool:latest /proc/1/root "$@"
}
drop_if() {
  local ctr=$1 ifname=$2 pid
  pid=$(docker inspect -f '{{.State.Pid}}' "$ctr" 2>/dev/null || echo 0)
  if [ "$pid" = "0" ]; then
    echo "skip $ctr"
    return 0
  fi
  if host nsenter -t "$pid" -n ip link show "$ifname" >/dev/null 2>&1; then
    host nsenter -t "$pid" -n ip link delete "$ifname"
    echo "deleted $ctr $ifname"
  else
    echo "absent $ctr $ifname"
  fi
}
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
echo "-- cables before --"
for n in clab-pan-d3l-leaf1 clab-pan-d3l-leaf2 clab-pan-d3l-spine1 clab-pan-d3l-spine2; do
  echo "== $n =="
  docker exec "$n" ip -br link | awk '/e1-3@|e1-4@|e1-5@|e1-6@|e1-7@|e1-8@/'
done
drop_if clab-pan-d3l-leaf1 e1-7
drop_if clab-pan-d3l-leaf1 e1-8
drop_if clab-pan-d3l-leaf2 e1-7
drop_if clab-pan-d3l-leaf2 e1-8
drop_if clab-pan-d3l-client5 eth1
drop_if clab-pan-d3l-client6 eth1
sed -i 's/\r$//' /tmp/start-fw-vms.sh /tmp/fw-rebuild-api.py
install -m 755 /tmp/start-fw-vms.sh /home/nokia/fw-vms/start-fw-vms.sh
bash /home/nokia/fw-vms/start-fw-vms.sh
echo "-- cables after --"
for n in clab-pan-d3l-leaf1 clab-pan-d3l-leaf2 clab-pan-d3l-spine1 clab-pan-d3l-spine2; do
  echo "== $n =="
  docker exec "$n" ip -br link | awk '/e1-3@|e1-4@|e1-5@|e1-6@|e1-7@|e1-8@/'
done
$K label toponode leaf1 firewall-zone=inside --overwrite
$K label toponode leaf2 firewall-zone=outside --overwrite
$K apply -f /tmp/pan-d3l-vnets.yaml -f /tmp/pan-d3l-interfaces.yaml -f /tmp/pan-d3l-fg2.yaml -f /tmp/pan-d3l-fw.yaml -f /tmp/pan-d3l-peering.yaml
$K patch router.services.eda.nokia.com fortigate --type json -p '[{"op":"replace","path":"/spec/type","value":"Simple"},{"op":"remove","path":"/spec/eviPool"}]' || echo "router-patch-skipped"
$K patch firewall.firewall.eda.labs fortigate --type json -p '[{"op":"remove","path":"/spec/peering/underlay"}]' || echo "underlay-already-gone"
$K patch firewallinterface.firewall.eda.labs fortigate-inside --type json -p '[{"op":"remove","path":"/spec/advanced"}]' || echo "inside-advanced-gone"
$K patch firewallinterface.firewall.eda.labs fortigate-outside --type json -p '[{"op":"remove","path":"/spec/advanced"}]' || echo "outside-advanced-gone"
$K delete interface.interfaces.eda.nokia.com leaf1-ethernet-1-8 leaf2-ethernet-1-8 --ignore-not-found
$K delete virtualnetwork.services.eda.nokia.com fg2-inside fg2-outside --ignore-not-found
$K delete bgpgroup.protocols.eda.nokia.com fortigate-ibgp --ignore-not-found
echo "-- firewall interfaces --"
$K get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,NIC:.spec.name,SIDE:.spec.side,ZONE:.spec.zone,NODE:.spec.attachment.node,IF:.spec.attachment.interface,VNET:.spec.attachment.virtualNetwork,ENCAP:.spec.attachment.encapType,VLAN:.spec.attachment.vlanID,BGP:.spec.bgp.mode,VNI:.spec.advanced.vni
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
echo "-- resources --"
$K get virtualnetworks.services.eda.nokia.com
$K get routers.services.eda.nokia.com fortigate fortigate-2 palo-alto -o custom-columns=NAME:.metadata.name,TYPE:.spec.type,SEL:.spec.nodeSelectors
REMOTE

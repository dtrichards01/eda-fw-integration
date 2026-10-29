#!/bin/bash
# Read-only: why leaf clients cannot reach the FortiGate 2 VXLAN gateways.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
q() {
  echo "-- $1"
  $K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n $NS query -l 60 -o json "$2" 2>&1 | python3 -c '
import json,sys
raw=sys.stdin.read()
try:
    rows=json.loads(raw)
except Exception:
    print(raw[:300]); sys.exit()
for r in rows:
    print(" ", json.dumps({k:v for k,v in r.items() if k != ".namespace.name"})[:240])
print("  rows", len(rows))
'
}
q "leaf network-instance interfaces on e1-7" '.namespace.node.srl.network-instance.interface fields [ name ] where ( name = "ethernet-1/7.0" )'
q "leaf VXLAN remote VTEPs (IMET)" '.namespace.node.srl.tunnel-interface.vxlan-interface.bridge-table.multicast-destinations.destination fields [ vni ]'
q "VTEP route 10.23.0.0/24 on leaves" '.namespace.node.srl.network-instance.route-table.ipv4-unicast.route fields [ next-hop-group, route-owner ] where ( ipv4-prefix = "10.23.0.0/24" )'
q "spine EVPN neighbors afi" '.namespace.node.srl.network-instance.protocols.bgp.neighbor.afi-safi fields [ admin-state, oper-state, received-routes, sent-routes, active-routes ] where ( .namespace.node.name = "spine1" )'
q "spine1 neighbor 10.23.0.1 policies" '.namespace.node.srl.network-instance.protocols.bgp.neighbor fields [ peer-group, import-policy, export-policy, session-state ] where ( peer-address = "10.23.0.1" )'
q "leaf system0 addresses" '.namespace.node.srl.interface.subinterface.ipv4.address fields [ ip-prefix ] where ( .namespace.node.srl.interface.name = "system0" )'
REMOTE

#!/bin/bash
# Read-only: EVPN routes between spine1 and FortiGate 2, and the session policy.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
TB="$K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n $NS query -l 100 -o json"
echo "== spine afi counts toward FortiGate 2"
$TB '.namespace.node.srl.network-instance.protocols.bgp.neighbor.afi-safi fields [ afi-safi-name, oper-state, received-routes, sent-routes, active-routes ]' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    peer=r[".namespace.node.srl.network-instance.protocols.bgp.neighbor.peer-address"]
    if peer.startswith(("10.23.","10.24.","11.0.0.")) and r.get("admin-state","enable")!="disable" and r.get("afi-safi-name") in ("evpn","ipv4-unicast"):
        print(" ", r[".namespace.node.name"], peer, r.get("afi-safi-name"), r.get("oper-state"), "rx", r.get("received-routes"), "tx", r.get("sent-routes"), "active", r.get("active-routes"))
'
echo "== spine1 neighbor 10.23.0.1 settings"
$TB '.namespace.node.srl.network-instance.protocols.bgp.neighbor where ( peer-address = "10.23.0.1" )' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    keep={k:v for k,v in r.items() if any(s in k for s in ("next-hop","policy","group","peer-as","local-as","evpn","multihop"))}
    print(" ", json.dumps(keep)[:900])
'
echo "== spine1 group fortigate-2-local-underlay"
$TB '.namespace.node.srl.network-instance.protocols.bgp.group where ( group-name = "fortigate-2-local-underlay" )' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    print(" ", json.dumps({k:v for k,v in r.items() if k != ".namespace.name"})[:900])
'
echo "== spine1 group afi-safi evpn"
$TB '.namespace.node.srl.network-instance.protocols.bgp.group.afi-safi where ( .namespace.node.name = "spine1" )' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    print(" ", json.dumps({k:v for k,v in r.items() if k != ".namespace.name"})[:500])
'
echo "== spine1 policy fortigate-2-local-underlay"
$TB '.namespace.node.srl.routing-policy.policy.statement where ( .namespace.node.name = "spine1" and .namespace.node.srl.routing-policy.policy.name = "fortigate-2-local-underlay" )' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    print(" ", json.dumps({k:v for k,v in r.items() if k not in (".namespace.name",".namespace.node.name")})[:600])
'
$TB '.namespace.node.srl.routing-policy.policy.statement.action where ( .namespace.node.name = "spine1" and .namespace.node.srl.routing-policy.policy.name = "fortigate-2-local-underlay" )' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    print(" ", json.dumps({k:v for k,v in r.items() if k not in (".namespace.name",".namespace.node.name")})[:600])
'
REMOTE

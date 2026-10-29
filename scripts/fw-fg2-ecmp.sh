#!/bin/bash
# Read-only: leaf next hops toward the FortiGate 2 VTEP subnet 10.23.0.0/24.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
TB="$K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n clab-pan-d3l query -l 400 -o json"
$TB '.namespace.node.srl.network-instance.route-table.ipv4-unicast.route fields [ next-hop-group ] where ( ipv4-prefix = "10.23.0.0/24" )' > /tmp/r.json
$TB '.namespace.node.srl.network-instance.route-table.next-hop-group.next-hop fields [ next-hop ]' > /tmp/g.json
$TB '.namespace.node.srl.network-instance.route-table.next-hop fields [ ip-address, subinterface ]' > /tmp/n.json
python3 - << 'PY'
import json
routes=json.load(open("/tmp/r.json")); groups=json.load(open("/tmp/g.json")); hops=json.load(open("/tmp/n.json"))
for r in routes:
    node=r[".namespace.node.name"]
    if not node.startswith("leaf"):
        continue
    gid=str(r["next-hop-group"])
    ids=[str(g["next-hop"]) for g in groups if g[".namespace.node.name"]==node and str(g.get(".namespace.node.srl.network-instance.route-table.next-hop-group.index"))==gid]
    out=[(h.get("ip-address"), h.get("subinterface")) for h in hops if h[".namespace.node.name"]==node and str(h.get("index")) in ids]
    print(node, "10.23.0.0/24 next hops", out)
PY
rm -f /tmp/r.json /tmp/g.json /tmp/n.json
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n clab-pan-d3l get firewalls.firewall.eda.labs -o json | python3 -c '
import json,sys
for item in json.load(sys.stdin)["items"]:
    spec=item.get("spec") or {}
    peering=spec.get("peering") or {}
    tenants=peering.get("tenants") or []
    print(item["metadata"]["name"], "vendor", spec.get("vendor"), "underlay", peering.get("underlay"))
    for t in tenants:
        print("  tenant", t.get("name"), t.get("mode"), "local", t.get("localAS"), "peer", t.get("peerAS"), "vnets", t.get("virtualNetworks"))
'
echo "-- ifaces --"
$K -n clab-pan-d3l get firewallinterfaces.firewall.eda.labs -o json | python3 -c '
import json,sys
for item in json.load(sys.stdin)["items"]:
    spec=item.get("spec") or {}
    att=spec.get("attachment") or {}
    bgp=spec.get("bgp") or {}
    adv=spec.get("advanced") or {}
    print(item["metadata"]["name"], "nic", spec.get("name"), "bgp", bgp.get("mode"), "adv", adv.get("underlay"), "vni", adv.get("vni"), "node", att.get("node"), "encap", att.get("encapType"), "vlan", att.get("vlanID"))
'
REMOTE

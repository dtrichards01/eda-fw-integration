#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n clab-pan-d3l get defaultbgppeers.protocols.eda.nokia.com spine1-fortigate-2 -o jsonpath='{.status}{"\n"}'
echo
$K -n clab-pan-d3l get defaultbgppeers.protocols.eda.nokia.com spine2-fortigate-2 -o jsonpath='{.status}{"\n"}'
echo
$K -n clab-pan-d3l get defaultbgpgroup.protocols.eda.nokia.com fortigate-2-underlay -o jsonpath='{.status.operationalState}{"\n"}'
echo "-- spine1 neighbor --"
docker exec clab-pan-d3l-spine1 sr_cli -d "show network-instance default protocols bgp neighbor 10.23.0.1"
echo "-- summary --"
docker exec clab-pan-d3l-spine1 sr_cli -d "show network-instance default protocols bgp summary" | awk '/Total UP|Configured peers/'
docker exec clab-pan-d3l-spine2 sr_cli -d "show network-instance default protocols bgp summary" | awk '/Total UP|Configured peers/'
echo "-- vnet ports --"
$K -n clab-pan-d3l get virtualnetwork.services.eda.nokia.com fg2-local fg2-remote -o json | python3 -c '
import json,sys
for item in json.load(sys.stdin)["items"]:
    print(item["metadata"]["name"])
    vlans=(item.get("spec") or {}).get("vlans") or []
    for vlan in vlans:
        for iface in vlan.get("interfaceSelector") or vlan.get("interfaces") or []:
            print(" ", iface)
        node=vlan.get("node") or vlan.get("interface")
        if node:
            print(" ", node)
'
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "=== firewalls ==="
$K -n "$NS" get firewall.firewall.eda.labs -o custom-columns=NAME:.metadata.name,VENDOR:.spec.vendor,URL:.spec.management.url
echo "=== interfaces ==="
$K -n "$NS" get firewallinterface.firewall.eda.labs -o json | python3 -c '
import json,sys
data=json.load(sys.stdin)
items=data.get("items") or []
if not items:
    print("none")
for item in items:
    spec=item.get("spec") or {}
    bgp=spec.get("bgp") or {}
    att=spec.get("attachment") or {}
    print(item["metadata"]["name"],
          "fw="+str(spec.get("firewall")),
          "nic="+str(spec.get("name")),
          "addr="+str(spec.get("address")),
          "vlan="+str(spec.get("vlanID")),
          "ping="+str(spec.get("allowPing")),
          "cfg="+str(spec.get("configureFirewall")),
          "tenant="+str(spec.get("tenant")),
          "zone="+str(spec.get("zone")),
          "mode="+str(bgp.get("mode")),
          "localAS="+str(bgp.get("localAS")),
          "peerAS="+str(bgp.get("peerAS")),
          "vnet="+str(att.get("virtualNetwork")),
          "node="+str(att.get("node")),
          "state="+str((item.get("status") or {}).get("operationalState")),
          "msg="+str((item.get("status") or {}).get("message")))
'
echo "=== vnets ==="
$K -n "$NS" get virtualnetworks.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,VNI:.status.bridgeDomain.vni --ignore-not-found
echo "=== collector ==="
$K -n eda-system logs deploy/eda-fwstatus --tail=80 | python3 -c '
import sys
for line in sys.stdin:
    if "palo" in line.lower() or "BGP" in line or "apply" in line or "firewall " in line:
        print(line.rstrip())
'
REMOTE

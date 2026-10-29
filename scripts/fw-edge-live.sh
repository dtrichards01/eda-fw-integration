#!/bin/bash
# Read-only: every edge Interface on the leaves and spines, with labels and encap.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K get interfaces.interfaces.eda.nokia.com -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    l=i["metadata"].get("labels",{})
    if l.get("eda.nokia.com/role") == "interSwitch": continue
    sp=i["spec"]; m=sp.get("members") or [{}]
    print(" ",i["metadata"]["name"], "role=%s vnet=%s" % (l.get("eda.nokia.com/role"), l.get("eda.nokia.com/vnet")), "encap", sp.get("encapType"), "desc", sp.get("description",""), "owner", [o.get("kind") for o in i["metadata"].get("ownerReferences") or []])
'
echo "== virtual networks"
$K get virtualnetworks.services.eda.nokia.com --no-headers | awk '{print "  "$1}'
echo "== standalone routers, irbs, bgp in namespace"
$K get routers.services.eda.nokia.com,irbinterfaces.services.eda.nokia.com,routedinterfaces.services.eda.nokia.com,bgpgroups.protocols.eda.nokia.com,bgppeers.protocols.eda.nokia.com,policys.routingpolicies.eda.nokia.com --no-headers 2>&1 | awk '{print "  "$1}'
REMOTE

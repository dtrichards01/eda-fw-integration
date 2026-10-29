#!/bin/bash
# Read-only: edge port labels and Firewall Interface VLANs before applying pan-d3l-vnets.yaml.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "== leaf edge interfaces and labels"
$K -n $NS get interfaces.interfaces.eda.nokia.com -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    n=i["metadata"]["name"]
    if n.startswith("leaf"):
        l=i["metadata"].get("labels",{})
        print(" ", n, "vnet="+l.get("eda.nokia.com/vnet","-"), "role="+l.get("eda.nokia.com/role","-"), "enabled", i["spec"].get("enabled"), "encap", i["spec"].get("encapType"))
'
echo "== firewall interface vlan and encap"
$K -n $NS get firewallinterfaces -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    s=i["spec"]
    print(" ", i["metadata"]["name"], "vlanID", s.get("vlanID"), "attachment", json.dumps(s.get("attachment")))
'
echo "== existing virtual networks"
$K -n $NS get virtualnetworks -o name
REMOTE

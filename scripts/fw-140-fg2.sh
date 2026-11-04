#!/bin/bash
# Why fortigate-2 interfaces have no configState. Read-only.
set -u
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "== fortigate-2 report interfaces"
$K -n $NS get firewallreports.firewall.eda.labs fortigate-2 -o json | python3 -c '
import json,sys
o=json.load(sys.stdin)
print("resourceVersion", o["metadata"].get("resourceVersion"), "lastChecked", o["spec"].get("lastChecked"), "state", o["spec"].get("operationalState"), "msg", o["spec"].get("message"))
for r in o["spec"].get("interfaces") or []: print(r)
'
echo "== palo-alto report interfaces"
$K -n $NS get firewallreports.firewall.eda.labs palo-alto -o json | python3 -c '
import json,sys
for r in json.load(sys.stdin)["spec"].get("interfaces") or []: print(r)
'
echo "== fortigate-2 interface specs"
$K -n $NS get firewallinterfaces.firewall.eda.labs fortigate-2-local fortigate-2-remote -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    s=i["spec"]; print(i["metadata"]["name"], {k:s.get(k) for k in ("firewall","name","configureFirewall","address","bgp")}, "deletion", i["metadata"].get("deletionTimestamp"), "status", i.get("status"))
'
echo "== collector lines for fortigate-2"
$K -n eda-system logs deploy/eda-fwstatus --since=10m | grep -E "fortigate-2" | grep -v withdraw | tail -8
REMOTE

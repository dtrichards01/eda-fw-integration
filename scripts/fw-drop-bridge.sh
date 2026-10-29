#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- interfaces with bridge --"
kubectl get firewallinterfaces.firewall.eda.labs -A -o json | python3 -c '
import json,sys
doc=json.load(sys.stdin)
for item in doc.get("items",[]):
    att=(item.get("spec") or {}).get("attachment") or {}
    if "bridge" in att:
        print(item["metadata"]["namespace"], item["metadata"]["name"], att.get("bridge"))
'
echo "-- removing bridge --"
kubectl get firewallinterfaces.firewall.eda.labs -A -o json | python3 -c '
import json,sys
doc=json.load(sys.stdin)
for item in doc.get("items",[]):
    att=(item.get("spec") or {}).get("attachment") or {}
    if "bridge" in att:
        print(item["metadata"]["namespace"]+" "+item["metadata"]["name"])
' | while read -r ns name; do
  kubectl -n "$ns" patch "firewallinterfaces.firewall.eda.labs" "$name" --type=json -p '[{"op":"remove","path":"/spec/attachment/bridge"}]'
done
echo "-- remaining --"
kubectl get firewallinterfaces.firewall.eda.labs -A -o json | python3 -c '
import json,sys
doc=json.load(sys.stdin)
n=0
for item in doc.get("items",[]):
    att=(item.get("spec") or {}).get("attachment") or {}
    if "bridge" in att:
        n+=1
        print("still", item["metadata"]["namespace"], item["metadata"]["name"])
print("left", n)
'
REMOTE

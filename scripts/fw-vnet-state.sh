#!/bin/bash
# Read-only: VNET status and the per-node state of their children, plus which ports carry the VNET labels.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
for v in pan-inside pan-outside fg-inside fg-outside; do
  echo "=================== VNET $v"
  $K get virtualnetworks.services.eda.nokia.com "$v" -o json | python3 -c '
import json,sys
d=json.load(sys.stdin); s=d.get("status") or {}
print(" status:", json.dumps({k:v for k,v in s.items() if not isinstance(v,(list,dict))}))
for k,v in s.items():
    if isinstance(v,(list,dict)): print(" ",k,":",json.dumps(v)[:900])
'
done
echo "=================== child kinds"
for kind in routers bridgedomains irbinterfaces vlans bgppeers bgpgroups; do
  echo "--- $kind"
  $K get $kind.services.eda.nokia.com -o json 2>/dev/null | python3 -c '
import json,sys
for i in json.load(sys.stdin).get("items",[]):
    n=i["metadata"]["name"]
    if not any(x in n for x in ("pan-","fg-","palo","fortigate")): continue
    s=i.get("status") or {}
    flat={k:v for k,v in s.items() if not isinstance(v,(list,dict))}
    nodes=s.get("nodes") or s.get("subInterfaces") or s.get("interfaces") or ""
    print(" ",n,json.dumps(flat)[:300])
    if nodes: print("    ",json.dumps(nodes)[:700])
' || true
done
echo "=================== ports labelled for each VNET"
for v in pan-inside pan-outside fg-inside fg-outside fg-inside-access fg-outside-access; do
  echo "--- eda.nokia.com/vnet=$v"
  $K get interfaces.interfaces.eda.nokia.com -l eda.nokia.com/vnet=$v -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin).get("items",[]):
    sp=i["spec"]; s=i.get("status") or {}
    m=sp.get("members") or []
    print("  ",i["metadata"]["name"],[x.get("node","")+":"+x.get("interface","") for x in m],"enc",sp.get("encapType"),"oper",s.get("operationalState"),"desc",sp.get("description",""))
'
done
REMOTE

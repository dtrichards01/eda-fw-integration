#!/bin/bash
# Read-only: Microsegmentation schema details, workflow definitions, node platforms, pools.
set -u
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
G=microsegmentation.eda.nokia.com
echo "== crd scopes"
for c in grouptags associationpolicies microsegmentationpolicies grouptagpoolsetups; do
  $K get crd $c.$G -o jsonpath='{.metadata.name} scope={.spec.scope}{"\n"}'
done
echo "== full schemas"
for c in grouptags associationpolicies grouptagpoolsetups; do
  $K get crd $c.$G -o json | python3 -c '
import json,sys
c=json.load(sys.stdin); v=[x for x in c["spec"]["versions"] if x.get("served")][-1]
s=v["schema"]["openAPIV3Schema"]["properties"]
print(c["metadata"]["name"]); print(json.dumps(s.get("spec"), indent=1)[:3500]); print("status keys", list((s.get("status") or {}).get("properties",{}).keys()))'
done
echo "== microseg manifest"
$K -n eda-system get manifest microsegmentation.eda.nokia.com -o json | python3 -c '
import json,sys
m=json.load(sys.stdin)["spec"]
print("version", m.get("version") or m.get("appInfo",{}).get("version"))
for comp in m.get("components",[]):
    k=list(comp.keys())
    print(" ", {x:(comp[x] if not isinstance(comp[x],dict) else {y:comp[x][y] for y in list(comp[x])[:6]}) for x in k})' 2>&1 | head -60
echo "== workflow definitions"
$K get workflowdefinitions.core.eda.nokia.com -A 2>/dev/null | grep -i -E "micro|grouptag" || $K api-resources | grep -i workflow
echo "== index allocation pools"
$K get indexallocationpools.core.eda.nokia.com -A 2>/dev/null | head -20
echo "== pan-d3l nodes"
$K -n clab-pan-d3l get toponodes -o custom-columns=NAME:.metadata.name,PLATFORM:.spec.platform,VERSION:.spec.version,OS:.spec.operatingSystem
echo "== pan-d3l bridge interfaces"
$K -n clab-pan-d3l get bridgeinterfaces.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,BD:.spec.bridgeDomain,IF:.spec.interface,VLAN:.spec.vlanID,OWNER:.metadata.ownerReferences[0].kind 2>/dev/null
echo "== vnet pan-inside bridge interfaces"
$K -n clab-pan-d3l get virtualnetworks.services.eda.nokia.com pan-inside -o json | python3 -c '
import json,sys
s=json.load(sys.stdin)["spec"]
for k in ("bridgeDomains","bridgeInterfaces","irbInterfaces","routedInterfaces","routers"):
    for i in s.get(k) or []: print(k, i.get("name"), json.dumps(i.get("spec"))[:260])'
echo "== a derived child example (labels/annotations/ownerRefs)"
$K -n clab-pan-d3l get defaultbgppeers.protocols.eda.nokia.com -o json 2>/dev/null | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"][:1]:
    md=i["metadata"]; print(md["name"], "labels", md.get("labels"), "ann", {k:v[:80] for k,v in (md.get("annotations") or {}).items()}, "owners", md.get("ownerReferences"))'
REMOTE

#!/bin/bash
# Read-only: Microsegmentation kinds on EDA #2, their spec fields, and what exists per namespace.
set -u
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
echo "== microsegmentation CRDs"
$K get crd -o name | grep -i microseg
for crd in $($K get crd -o name | grep -i microseg | sed 's#.*/##'); do
  echo "== $crd"
  $K get crd "$crd" -o json | python3 -c '
import json,sys
c=json.load(sys.stdin)
v=[x for x in c["spec"]["versions"] if x.get("served")][-1]
spec=v["schema"]["openAPIV3Schema"]["properties"].get("spec",{})
def show(p, pre, depth):
    for k,s in (p.get("properties") or {}).items():
        t=s.get("type","")
        extra=""
        if s.get("enum"): extra=" enum="+",".join(map(str,s["enum"]))[:120]
        d=(s.get("description") or "").replace("\n"," ")[:110]
        print("  "*depth+"%s%s %s%s | %s" % (pre,k,t,extra,d))
        if depth<3:
            if t=="object": show(s, "", depth+1)
            if t=="array" and isinstance(s.get("items"),dict): show(s["items"], "[]", depth+1)
print("version", v["name"], "required", spec.get("required"))
show(spec, "", 1)
'
  echo "  objects:"; $K get "$crd" -A --no-headers 2>/dev/null | awk '{print "   ", $1, $2}' | head -20
done
echo "== microseg app installed?"
$K -n eda-system get manifests.core.eda.nokia.com 2>/dev/null | grep -i micro || $K -n eda-system get manifest 2>/dev/null | grep -i micro
REMOTE

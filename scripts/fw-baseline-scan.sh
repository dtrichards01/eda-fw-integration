#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- scan --"
$K api-resources --verbs=list --namespaced -o name | while read -r r; do
  out=$($K -n clab-pan-d3l get "$r" -o json 2>/dev/null || true)
  echo "$out" | python3 -c '
import json,sys
raw=sys.stdin.read().strip()
if not raw: raise SystemExit
try: d=json.loads(raw)
except Exception: raise SystemExit
items=d.get("items") or []
for item in items:
    blob=json.dumps(item.get("status") or {})
    low=blob.lower()
    if "reconcil" in low or "mis-align" in low or "misalign" in low or "kubectl" in low:
        print(item.get("kind"), item["metadata"]["name"])
        print(blob[:500])
        print("---")
' || true
done
echo "-- scan done --"
REMOTE

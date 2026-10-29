#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- installers --"
kubectl get appinstallers.appstore.eda.nokia.com -A
echo "-- firewall installer --"
kubectl get appinstallers.appstore.eda.nokia.com -A -o json | python3 -c '
import json,sys
doc=json.load(sys.stdin)
for item in doc.get("items",[]):
    spec=item.get("spec") or {}
    name=(spec.get("app") or spec.get("appId") or item["metadata"]["name"])
    blob=json.dumps(spec)
    if "firewall" in blob or "firewall" in item["metadata"]["name"]:
        st=item.get("status") or {}
        print(item["metadata"]["namespace"], item["metadata"]["name"])
        print(" spec keys", sorted(spec))
        print(" status keys", sorted(st))
        conds=st.get("conditions") or []
        for c in conds:
            print(" ", c.get("type"), c.get("status"), c.get("reason"), (c.get("message") or "")[:180])
'
echo "-- ce find ui schema --"
POD=$(kubectl -n eda-system get pods -l eda.nokia.com/app=eda-ce -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
if [ -z "$POD" ]; then
  POD=$(kubectl -n eda-system get pods -o name | grep eda-ce | head -1 | cut -d/ -f2)
fi
echo "ce pod $POD"
kubectl -n eda-system exec "$POD" -- sh -c 'find /app -name "*firewall*" -o -name "*ui*schema*" 2>/dev/null | head -40'
REMOTE

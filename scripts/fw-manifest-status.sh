#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- manifests --"
kubectl -n eda-system get manifests.core.eda.nokia.com
echo "-- firewall manifest status yaml --"
kubectl -n eda-system get manifests.core.eda.nokia.com firewall.eda.labs -o yaml | awk 'BEGIN{p=0} /^status:/{p=1} p{print} /^spec:/{if(p) exit}'
echo "-- services status conditions --"
kubectl -n eda-system get manifests.core.eda.nokia.com -o json | python3 -c '
import json,sys
doc=json.load(sys.stdin)
for item in doc["items"]:
    name=item["metadata"]["name"]
    st=item.get("status") or {}
    conds=st.get("conditions") or []
    brief="; ".join(f"{c.get(\"type\")}={c.get(\"status\")}" for c in conds) or "no-conditions"
    print(f"{name}: {brief}")
'
REMOTE

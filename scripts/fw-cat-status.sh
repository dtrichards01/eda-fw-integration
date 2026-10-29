#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system get catalog private-catalog-eda -o json | python3 -c '
import json,sys
doc=json.load(sys.stdin)
spec=doc.get("spec") or {}
st=doc.get("status") or {}
print("spec", sorted(spec))
print("status", sorted(st))
for k,v in st.items():
    if k=="conditions":
        for c in v:
            print(c.get("type"), c.get("status"), (c.get("message") or "")[:160])
    elif not isinstance(v,(dict,list)):
        print(k, v)
'
REMOTE

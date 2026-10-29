#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
POD=eda-toolbox-5bc8bd58bd-fqdnp
kubectl -n eda-system exec "$POD" -- edactl -n clab-pan-d3l query -o json '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall' > /tmp/fw-eql.json
python3 - << 'PY'
import json
rows=json.load(open("/tmp/fw-eql.json"))
print("rows", len(rows))
for row in rows:
    st=row.get("status")
    print(row.get("name"), "status", None if st is None else list(st)[:8])
PY
echo "-- columns --"
kubectl -n eda-system exec eda-ce-cbbcc7996-mwhpc -- sh -c 'grep -A 20 ui-default-columns /app/run/app-publish/firewall/openapiv3/eda_oas_firewall.eda.labs_firewalls.json | head -25'
REMOTE

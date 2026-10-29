#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system exec eda-toolbox-5bc8bd58bd-fqdnp -- edactl -n clab-pan-d3l query -o json '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewallinterface' > /tmp/fw-if.json
python3 - << 'PY'
import json
rows=json.load(open("/tmp/fw-if.json"))
print("rows", len(rows))
for row in rows:
    st=row.get("status") or {}
    print(row.get("name"), st.get("operationalState"), st.get("observedAddress"))
PY
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- se errors --"
kubectl -n eda-system logs eda-se-84f7497b4b-9mpg2 --tail=3000 | grep -i firewall | grep -Ei 'error|exception|fail|update_cr' | tail -30
echo "-- one object keys --"
kubectl -n eda-system exec eda-toolbox-5bc8bd58bd-fqdnp -- edactl -n clab-pan-d3l query -o json '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall where (name = "palo-alto")' > /tmp/fw-one.json
python3 - << 'PY'
import json
raw=open("/tmp/fw-one.json").read()
doc=json.loads(raw[raw.find("["):] if raw.strip().startswith("[") or "[" in raw[:20] else raw)
if isinstance(doc, dict):
    rows=doc.get("items") or [doc]
else:
    rows=doc
row=rows[0]
print("top", sorted(row))
st=row.get("status") or {}
print("status", sorted(st))
print("state", st.get("operationalState"), "health", st.get("health"), "checked", st.get("lastChecked"))
PY
REMOTE

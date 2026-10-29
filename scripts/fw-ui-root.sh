#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
TB=eda-toolbox-5bc8bd58bd-fqdnp
kubectl -n eda-system exec "$TB" -- edactl schema .namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall > /tmp/fw-schema.json
kubectl -n eda-system exec "$TB" -- edactl schema .namespace.resources.cr.firewall_eda_labs.v1alpha1.firewallinterface > /tmp/fw-if-schema.json
python3 - << 'PY'
import json
for path in ("/tmp/fw-schema.json","/tmp/fw-if-schema.json"):
    raw=open(path).read()
    # edactl may prefix a log line
    start=raw.find("{")
    doc=json.loads(raw[start:])
    x=doc.get("x-eda-nokia-com") or {}
    print("==", path, "root x keys", sorted(x))
    for k,v in x.items():
        if k!="ui-default-columns":
            print(" ", k, v if not isinstance(v,(dict,list)) else json.dumps(v)[:300])
    print(" columns", x.get("ui-default-columns"))
    print(" props", [p for p in (doc.get("properties") or {}) if p in ("deviations","alarms","status","spec")])
PY
echo "-- fe --"
kubectl -n eda-system exec eda-fe-69df9b76bc-cdfxw -- sh -c 'ls /usr/share/nginx/html 2>/dev/null | head'
REMOTE

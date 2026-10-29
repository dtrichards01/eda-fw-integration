#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- api --"
kubectl -n eda-system logs deploy/eda-api --since=90m | grep -i firewall | grep -Ei 'error|fail|query|eql' | tail -15 || true
echo "-- sa --"
kubectl -n eda-system logs deploy/eda-sa --since=90m | grep -i firewall | tail -15 || true
echo "-- vnet schema keys --"
TB=eda-toolbox-5bc8bd58bd-fqdnp
kubectl -n eda-system exec "$TB" -- edactl schema .namespace.resources.cr.services_eda_nokia_com.v1.virtualnetwork > /tmp/vnet-schema.json 2>/tmp/vnet-schema.err || true
python3 - << 'PY'
raw=open("/tmp/vnet-schema.json").read()
err=open("/tmp/vnet-schema.err").read()[:200]
print("err", err.replace("\n"," "))
start=raw.find("{")
if start<0:
    print("no json", raw[:200])
else:
    import json
    doc=json.loads(raw[start:])
    x=doc.get("x-eda-nokia-com") or {}
    print("vnet x", sorted(x))
    for k in ("table-expression","where-expression","table-prefix-expression","ui-default-columns"):
        if k in x:
            print(k, x[k])
PY
REMOTE

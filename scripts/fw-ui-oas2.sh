#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
POD=eda-ce-cbbcc7996-mwhpc
echo "-- live firewall oas columns --"
kubectl -n eda-system exec "$POD" -- python3 -c '
import json
p="/app/run/app-publish/firewall/openapiv3/eda_oas_firewall.eda.labs_firewalls.json"
doc=json.load(open(p))
x=doc.get("x-eda-nokia-com") or {}
print("top keys", sorted(x))
print("columns", x.get("ui-default-columns"))
print("type", type(x.get("ui-default-columns")).__name__)
'
echo "-- edactl --"
kubectl -n eda-system exec eda-toolbox-5bc8bd58bd-fqdnp -- edactl --help | head -80
REMOTE

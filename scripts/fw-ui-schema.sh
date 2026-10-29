#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- manifest status --"
kubectl -n eda-system get manifest firewall.eda.labs -o json | python3 -c '
import json,sys
m=json.load(sys.stdin)
st=m.get("status") or {}
print("git", (m.get("spec") or {}).get("gitReference"))
print("status keys", list(st)[:20])
conds=st.get("conditions") or []
for c in conds:
    print(c.get("type"), c.get("status"), (c.get("message") or "")[:300])
'
echo "-- ce oas columns --"
POD=eda-ce-cbbcc7996-mwhpc
kubectl -n eda-system exec "$POD" -- sh -c 'python3 -c "
import json
for p in [\"/app/run/app-publish/firewall/openapiv3/eda_oas_firewall.eda.labs_firewalls.json\",\"/app/run/app-publish/firewall/openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json\",\"/app/run/app-publish/firewall/openapiv3/eda_oas_firewall.eda.labs_firewallreports.json\"]:
    d=json.load(open(p))
    x=d.get(\"x-eda-nokia-com\") or {}
    print(p.split(\"/\")[-1], \"columns\", type(x.get(\"ui-default-columns\")).__name__, x.get(\"ui-default-columns\"))
"' 2>/dev/null || kubectl -n eda-system exec "$POD" -- sh -c 'grep -n ui-default-columns /app/run/app-publish/firewall/openapiv3/*.json'
echo "-- manifest ui --"
kubectl -n eda-system get manifest firewall.eda.labs -o json | python3 -c '
import json,sys
m=json.load(sys.stdin)
# components may only be in git, not on the manifest CR
print("spec keys", list((m.get("spec") or {})))
'
REMOTE

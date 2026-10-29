#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system get manifest firewall.eda.labs -o json | python3 -c '
import json,sys
m=json.load(sys.stdin)
comps=(m.get("spec") or {}).get("components") or []
print("components", len(comps))
for c in comps:
    if "crd" in c:
        crd=c["crd"]
        names=(crd.get("names") or {})
        ui=crd.get("ui")
        print("CRD", names.get("kind"), "ui", ui, "schema", (crd.get("schema") or "")[-40:])
    elif "script" in c:
        s=c["script"]
        print("SCRIPT", s.get("type"), s.get("path"), (s.get("trigger") or {}).get("kind"))
    else:
        print("OTHER", list(c))
'
echo "-- image --"
kubectl -n eda-system get manifest firewall.eda.labs -o jsonpath='{.spec.image}{"\n"}{.spec.appInfo.appImageDigest}{"\n"}'
echo
echo "-- recent manifest events --"
kubectl -n eda-system get events --field-selector involvedObject.name=firewall.eda.labs --sort-by=.lastTimestamp 2>/dev/null | tail -15
REMOTE

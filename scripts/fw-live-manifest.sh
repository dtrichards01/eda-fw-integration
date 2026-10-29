#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system get manifest firewall.eda.labs -o json > /tmp/fw-manifest.json
python3 - << 'PY'
import json
m=json.load(open("/tmp/fw-manifest.json"))
print("image", (m.get("spec") or {}).get("image"))
print("git", (m.get("spec") or {}).get("gitReference"))
for c in (m.get("spec") or {}).get("components") or []:
    if "crd" in c:
        crd=c["crd"]
        print("CRD", (crd.get("names") or {}).get("kind"), "ui", crd.get("ui"), "expose", (crd.get("api") or {}).get("expose"))
    elif "script" in c:
        s=c["script"]
        print("SCRIPT", s.get("type"), (s.get("trigger") or {}).get("kind"), s.get("path"))
PY
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- secrets --"
kubectl -n eda-system get secrets -o custom-columns=NAME:.metadata.name,TYPE:.type --no-headers
echo "-- ce volumes --"
kubectl -n eda-system get deploy -o name | grep -E 'eda-ce|app-install|catalog' || true
kubectl -n eda-system get deploy eda-ce -o json | python3 -c '
import json,sys
doc=json.load(sys.stdin)
pod=doc["spec"]["template"]["spec"]
print("pullSecrets", [s.get("name") for s in pod.get("imagePullSecrets") or []])
for c in pod.get("containers",[]):
    print("container", c["name"])
    for e in c.get("env") or []:
        if e.get("valueFrom"):
            print(" env", e["name"], list(e["valueFrom"].keys()))
        else:
            name=e["name"].lower()
            if any(k in name for k in ("token","pass","secret","key","registry","ghcr")):
                print(" env", e["name"], "<redacted>")
for v in pod.get("volumes") or []:
    print(" vol", v.get("name"), ",".join(v.keys()))
'
REMOTE

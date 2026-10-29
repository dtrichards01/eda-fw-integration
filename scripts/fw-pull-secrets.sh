#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system get secrets -o json | python3 -c '
import json,sys,base64
doc=json.load(sys.stdin)
for item in doc.get("items",[]):
    t=item.get("type")
    if t not in ("kubernetes.io/dockerconfigjson","kubernetes.io/dockercfg"):
        continue
    data=item.get("data") or {}
    raw=data.get(".dockerconfigjson") or data.get(".dockercfg") or ""
    try:
        cfg=json.loads(base64.b64decode(raw))
    except Exception:
        print(item["metadata"]["name"], t, "unreadable")
        continue
    auths=cfg.get("auths") or {}
    print(item["metadata"]["name"], ",".join(sorted(auths)))
'
REMOTE

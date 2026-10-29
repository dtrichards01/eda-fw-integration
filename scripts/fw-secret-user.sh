#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
python3 - << 'PY'
import base64, json, subprocess
for name in ("appstore-gh-registry", "gh-catalog"):
    raw = subprocess.check_output(["kubectl","-n","eda-system","get","secret",name,"-o","json"])
    doc = json.loads(raw)
    user = base64.b64decode(doc["data"]["username"]).decode()
    print(name, user)
PY
REMOTE

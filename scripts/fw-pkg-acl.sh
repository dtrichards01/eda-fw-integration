#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system get secret appstore-eda-apps-registry-image-pull -o json | python3 -c '
import json,sys,base64
doc=json.load(sys.stdin)
raw=base64.b64decode(doc["data"][".dockerconfigjson"])
cfg=json.loads(raw)
auth=cfg["auths"]["ghcr.io"]["auth"]
user=base64.b64decode(auth).decode().split(":",1)[0]
print("pull-user", user)
'
REMOTE
echo "-- local gh --"
gh api user --jq .login
gh api "/users/dtrichards01/packages/container/private-eda-registry%2Ffwstatus" --jq '{name:.name,visibility:.visibility,owner:.owner.login}'
gh api "/users/dtrichards01/packages/container/private-eda-registry%2Ffirewall" --jq '{name:.name,visibility:.visibility,owner:.owner.login}'

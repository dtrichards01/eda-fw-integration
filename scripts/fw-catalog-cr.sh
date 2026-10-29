#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system get catalog private-catalog-eda -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
spec=d.get("spec") or {}
status=d.get("status") or {}
print("url", spec.get("url"))
print("spec-keys", sorted(spec))
print("status-keys", sorted(status))
for k in ("gitRevision","lastRefreshTime","message","auth","remote"):
    if k in status:
        print(k, status.get(k))
'
REMOTE

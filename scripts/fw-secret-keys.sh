#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
for s in appstore-gh-registry gh-catalog git-secret; do
  echo "== $s =="
  kubectl -n eda-system get secret "$s" -o json | python3 -c '
import json,sys
doc=json.load(sys.stdin)
print("type", doc.get("type"))
for k,v in (doc.get("data") or {}).items():
    print("key", k, "bytes", len(v))
'
done
REMOTE

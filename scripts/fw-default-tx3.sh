#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
for id in 4130 4128 4126 4108; do
  echo "==== $id ===="
  $K -n eda-system get transactionresult.core.eda.nokia.com transaction-00000$id -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)["spec"]
print("result", d.get("result"))
print("inputs", [(i.get("gvk"), i.get("name"), i.get("action")) for i in d.get("inputResources") or []])
errs=d.get("applicationErrors") or []
for e in errs:
    print(e.get("gvk"), e.get("name"), e.get("errors"))
'
done
REMOTE

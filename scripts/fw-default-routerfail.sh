#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
for id in 4150 4151 4157 4163; do
  echo "==== $id ===="
  $K -n eda-system get transactionresult.core.eda.nokia.com transaction-00000$id -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)["spec"]
print("result", d.get("result"))
print("keys", sorted(d))
print("errors", d.get("applicationErrors"))
print("inputs", [(i.get("gvk"), i.get("name")) for i in d.get("inputResources") or []])
'
done
echo "-- log context --"
$K -n eda-system logs deploy/eda-ce --tail=4000 | awk '/failed to process individual change/{print; getline; print; getline; print}' | tail -n 20
REMOTE

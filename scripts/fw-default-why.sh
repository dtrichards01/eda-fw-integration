#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
for id in 4153 4155 4156; do
  echo "==== $id ===="
  $K -n eda-system get transactionresult.core.eda.nokia.com transaction-00000$id -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)["spec"]
print("result", d.get("result"))
print("inputs", [i.get("name") for i in d.get("inputResources") or []])
for e in d.get("applicationErrors") or []:
    print(e.get("name"), e.get("errors"))
'
done
echo "-- if ann --"
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get defaultinterface.routing.eda.nokia.com spine1-fortigate-2 -o jsonpath='{.metadata.annotations.core\.eda\.nokia\.com/failed-transaction}{" "}{.metadata.annotations.core\.eda\.nokia\.com/running-version}{"\n"}' | head -c 200
echo
REMOTE

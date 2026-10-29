#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- router versions --"
for n in fortigate fortigate-2 palo-alto; do
  echo "== $n =="
  $K -n clab-pan-d3l get router.services.eda.nokia.com "$n" -o jsonpath='{.apiVersion}{"\n"}{.metadata.annotations.core\.eda\.nokia\.com/failed-transaction}{"\n"}'
  $K -n clab-pan-d3l get router.services.eda.nokia.com "$n" -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
ann=d["metadata"].get("annotations") or {}
print("ann keys", sorted(ann))
rv=ann.get("core.eda.nokia.com/running-version","")
print("running has spec", "spec" in rv)
print("status", json.dumps(d.get("status") or {})[:400])
'
done
echo "-- tx 3755 --"
$K get transactions.core.eda.nokia.com -A | head
$K get transactionresults.core.eda.nokia.com -A | awk 'NR==1 || /3755|3880|fg-inside/' | head
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- dcgw vnet-1 keys --"
$K -n clab-srl-leaf-spine-dcgw get virtualnetwork.services.eda.nokia.com vnet-1 -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
s=d["spec"]
print("routers", len(s.get("routers") or []))
print("irb", len(s.get("irbInterfaces") or []))
print("protocols", list((s.get("protocols") or {})))
print("ann", d["metadata"].get("annotations"))
'
echo "-- touch router+vnet --"
$K -n clab-pan-d3l annotate router.services.eda.nokia.com fortigate reconcile-trigger=baseline --overwrite
$K -n clab-pan-d3l annotate virtualnetwork.services.eda.nokia.com fg-inside reconcile-trigger=baseline --overwrite
sleep 8
echo "-- latest tx --"
$K -n eda-system get transactionresults.core.eda.nokia.com --sort-by=.metadata.creationTimestamp | tail -n 5
REMOTE

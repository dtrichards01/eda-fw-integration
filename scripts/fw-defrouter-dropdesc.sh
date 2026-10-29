#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
for n in spine1 spine2; do
  $K -n "$NS" patch defaultrouter.routing.eda.nokia.com "$n" --type=json -p '[{"op":"remove","path":"/spec/description"}]'
  $K -n "$NS" annotate defaultrouter.routing.eda.nokia.com "$n" core.eda.nokia.com/reconcile-trigger=drop-desc --overwrite
done
sleep 12
echo "-- running --"
for n in spine1 spine2 spine1-fortigate-2 spine2-fortigate-2; do
  echo -n "$n "
  $K -n "$NS" get defaultrouter.routing.eda.nokia.com "$n" -o jsonpath='rv={.metadata.annotations.core\.eda\.nokia\.com/running-version} fail={.metadata.annotations.core\.eda\.nokia\.com/failed-transaction}{"\n"}' 2>/dev/null \
    || $K -n "$NS" get defaultinterface.routing.eda.nokia.com "$n" -o jsonpath='rv={.metadata.annotations.core\.eda\.nokia\.com/running-version} fail={.metadata.annotations.core\.eda\.nokia\.com/failed-transaction}{"\n"}'
done
echo "-- latest failed txs --"
$K -n eda-system get transactionresult.core.eda.nokia.com --sort-by=.metadata.creationTimestamp -o json | python3 -c '
import json,sys
items=json.load(sys.stdin)["items"][-8:]
for it in items:
  s=it["spec"]
  if s.get("result")!="Failed":
    continue
  names=[(i.get("gvk","").split(",")[-1], i.get("name")) for i in s.get("inputResources") or []]
  te=s.get("targetErrors") or []
  ae=s.get("applicationErrors") or []
  print(it["metadata"]["name"], names)
  for t in te:
    for e in t.get("errors") or []:
      print(" ", t.get("name"), e[:240])
  for a in ae:
    print(" ", a.get("error") or a)
'
REMOTE

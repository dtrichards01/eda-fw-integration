#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
scp -i "$KEY" -o StrictHostKeyChecking=accept-new /mnt/c/Users/darrenri/Projects/eda-fw-integration/pan-d3l-fg2-underlay.yaml nokia@100.124.186.51:/tmp/pan-d3l-fg2-underlay.yaml
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K apply -f /tmp/pan-d3l-fg2-underlay.yaml
rm -f /tmp/pan-d3l-fg2-underlay.yaml
sleep 15
NS=clab-pan-d3l
echo "-- routers --"
$K -n "$NS" get defaultrouters.routing.eda.nokia.com -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState,RV:.metadata.annotations.core\.eda\.nokia\.com/running-version,FAIL:.metadata.annotations.core\.eda\.nokia\.com/failed-transaction
echo "-- interfaces --"
$K -n "$NS" get defaultinterfaces.routing.eda.nokia.com -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState,RV:.metadata.annotations.core\.eda\.nokia\.com/running-version,FAIL:.metadata.annotations.core\.eda\.nokia\.com/failed-transaction
echo "-- bgp --"
$K -n "$NS" get defaultbgpgroups.protocols.eda.nokia.com,defaultbgppeers.protocols.eda.nokia.com -o custom-columns=KIND:.kind,NAME:.metadata.name,STATE:.status.operationalState,RV:.metadata.annotations.core\.eda\.nokia\.com/running-version,FAIL:.metadata.annotations.core\.eda\.nokia\.com/failed-transaction
echo "-- latest spine target --"
$K -n eda-system get transactionresult.core.eda.nokia.com --sort-by=.metadata.creationTimestamp -o json | python3 -c '
import json,sys
items=json.load(sys.stdin)["items"]
shown=0
for it in reversed(items):
    s=it["spec"]
    names=[i.get("name") for i in s.get("inputResources") or []]
    if "spine1" not in names:
        continue
    print(it["metadata"]["name"], s.get("result"), s.get("timestamp"))
    for t in s.get("targetErrors") or []:
        for e in t.get("errors") or []:
            print(" ", t.get("name"), e[:300])
    for a in (s.get("applicationErrors") or [])[:6]:
        print(" ", a.get("error") or a)
    shown += 1
    if shown >= 2:
        break
'
REMOTE

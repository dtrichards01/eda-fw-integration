#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n clab-pan-d3l get defaultrouter.routing.eda.nokia.com spine1 -o yaml | awk '/^spec:/,/^status:/'
echo "---- last tx full target ----"
$K -n eda-system get transactionresult.core.eda.nokia.com --sort-by=.metadata.creationTimestamp -o json | python3 -c '
import json,sys
items=json.load(sys.stdin)["items"]
for it in reversed(items):
    s=it["spec"]
    names=[i.get("name") for i in s.get("inputResources") or []]
    if "spine1" in names and s.get("result")=="Failed":
        print(it["metadata"]["name"], s.get("timestamp"))
        for t in s.get("targetErrors") or []:
            print(t.get("name"))
            for e in t.get("errors") or []:
                print(e)
        break
'
REMOTE

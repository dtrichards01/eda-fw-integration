#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n eda-system"
$K get transactionresults.core.eda.nokia.com -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
for item in d["items"]:
    spec=item["spec"]
    names=[i.get("name") for i in spec.get("inputResources") or []]
    if "spine1" not in names and "spine1-fortigate-2" not in names:
        continue
    errs=[]
    for e in spec.get("applicationErrors") or []:
        errs.append((e.get("name"), e.get("errors")))
    if not errs:
        continue
    print(item["metadata"]["name"], spec.get("result"), names)
    for row in errs:
        print(" ", row)
'
REMOTE

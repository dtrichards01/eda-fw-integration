#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get virtualnetwork.services.eda.nokia.com fg2-local fg2-remote -o json" | python3 -c '
import json,sys
data=json.load(sys.stdin)
for item in data["items"]:
    spec=item.get("spec") or {}
    print(item["metadata"]["name"], "spec-keys", sorted(spec))
    print(json.dumps({k:spec[k] for k in spec if k in ("vlans","vlan","interfaces","bridgeDomains","selectors","interfaceSelector")}, default=str)[:2000])
'

#!/bin/bash
# Read-only: how virtual networks, IRB interfaces and microsegmentation GroupTags look in clab-pan-d3l.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K get virtualnetworks.services.eda.nokia.com
$K get virtualnetworks.services.eda.nokia.com pan-inside -o json | python3 -c '
import json,sys; o=json.load(sys.stdin); s=o["spec"]
print("spec keys:", list(s))
for k in ("irbInterfaces","routers","bridgeDomains"):
    for e in s.get(k) or []:
        print(k, json.dumps(e)[:400])'
$K get irbinterfaces.services.eda.nokia.com 2>&1 | head -20
$K get grouptags.microsegmentation.eda.nokia.com 2>&1 | head -5 || true
kubectl --context admin@eda-compute-cluster api-resources 2>/dev/null | grep -i -E 'grouptag|associationpolic|microsegmentationpolic' || true
REMOTE

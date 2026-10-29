#!/bin/bash
# Read-only: NodeProfile onboarding settings and connector-created objects for pan-d3l (no passwords printed).
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K get nodeprofile pan-d3l-srlinux-26.7.1 -o json | python3 -c '
import json,sys
sp=json.load(sys.stdin)["spec"]
for k,v in sp.items():
    if "password" in k.lower(): v="<set>" if v else ""
    if k in ("yang","images","annotate","llmDb"): v=str(v)[:80]
    print("  %s: %s" % (k, json.dumps(v)[:200]))'
echo "== toponode leaf1 spec"
$K get toponode leaf1 -o json | python3 -c '
import json,sys
print(json.dumps(json.load(sys.stdin)["spec"])[:600])'
echo "== integrate command"
grep -m5 -iE "integrate|onboard|bootstrap" /home/nokia/pan-d3l/integrate.log | cut -c1-200
ls /home/nokia/pan-d3l/clab-pan-d3l/ | head -20
REMOTE

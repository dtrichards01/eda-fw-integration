#!/bin/bash
# Read-only: node sync state and the errors of the most recent failed transactions.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
T="$K -n eda-system exec deploy/eda-toolbox -- edactl"
echo "== nodes"
$K -n clab-pan-d3l get toponodes -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    s=i.get("status") or {}
    print(" ",i["metadata"]["name"],s.get("node-state"),s.get("npp-state"))'
echo "== recent transactions"
$T transaction 2>&1 | tail -12
for id in $($T transaction 2>/dev/null | awk '$2=="FAILED" {print $1}' | tail -3); do
  echo "=================== transaction $id"
  $T transaction "$id" 2>&1 | grep -viE "^\s*$" | grep -iE "error|fail|reason|invalid|not |cannot|missing|conflict|denied|message" | head -25
done
REMOTE

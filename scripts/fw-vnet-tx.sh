#!/bin/bash
# Read-only: why fg-inside and fg-outside have no status.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "== recent transactions"
$K -n eda-system exec deploy/eda-toolbox -- edactl transaction 2>&1 | tail -6
last=$($K -n eda-system exec deploy/eda-toolbox -- edactl transaction 2>/dev/null | awk 'NR>1 {print $1}' | sort -n | tail -3)
for id in $last; do
  echo "== transaction $id"
  $K -n eda-system exec deploy/eda-toolbox -- edactl transaction "$id" 2>&1 | grep -i -E "fg-|error|fail|state|result" | head -15
done
echo "== fg-inside status"
$K -n $NS get virtualnetwork fg-inside -o jsonpath='{.status}' | cut -c1-600; echo
REMOTE

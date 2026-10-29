#!/bin/bash
# Read-only: why the FortiGate 2 interface intents emitted nothing.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
TB="$K -n eda-system exec deploy/eda-toolbox --"
echo "== recent transactions"
$TB edactl transaction 2>&1 | tail -8
last=$($TB edactl transaction 2>/dev/null | awk 'NR>1 && $1 ~ /^[0-9]+$/ {id=$1} END {print id}')
for id in $((last-2)) $((last-1)) $last; do
  echo "== transaction $id"
  $TB edactl transaction $id 2>&1 | grep -v -E "^\s*$" | head -40
done
echo "== ce log firewall"
$K -n eda-system logs deploy/eda-ce --since=6m 2>/dev/null | grep -i -E "firewall|fortigate-2" | tail -15
REMOTE

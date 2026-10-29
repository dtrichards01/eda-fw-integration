#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
for term in ui-format uiFormat operational-state OperationalStatus StatusIcon statusIcon ArrowUp circle-up; do
  echo "== $term =="
  $K -n eda-system exec deploy/eda-api -- grep -l "$term" /app/views/assets/*.js | head -n 5
done
REMOTE

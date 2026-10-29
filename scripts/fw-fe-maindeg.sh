#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{90}Degraded.{90}" /app/views/assets/Main-Dkx9IDGu.js | head -n 15'
echo "==== op ===="
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{40}operationalState.{50}" /app/views/assets/Main-Dkx9IDGu.js | head -n 15'
REMOTE

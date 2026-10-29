#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- kinds --"
$K api-resources --no-headers | awk 'BEGIN{IGNORECASE=1} /router|config/{print}'
echo "-- find name --"
$K get crds -o name | awk 'BEGIN{IGNORECASE=1} /router|configmap/{print}' | head
REMOTE

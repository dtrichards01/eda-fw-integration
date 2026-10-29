#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- resources --"
$K api-resources --no-headers | awk 'BEGIN{IGNORECASE=1} /openapi|schema|catalog|appinstall|application/{print}'
echo "-- cm names --"
$K -n eda-system get cm -o name | awk 'BEGIN{IGNORECASE=1} /service|openapi|firewall|oas/{print}' | head -n 40
REMOTE

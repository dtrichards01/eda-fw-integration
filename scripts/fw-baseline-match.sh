#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K explain policy.spec.statements.match | head -n 40
echo "---- bgp match ----"
$K explain policy.spec.statements.match.bgp | head -n 40
echo "---- families ----"
$K explain policy.spec.statements.match.families | head -n 20
REMOTE

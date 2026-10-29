#!/bin/bash
# Read-only: routing Policy statement match/action schema.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
$K explain policys.routingpolicies.eda.nokia.com.spec.statements.match 2>&1 | sed -n '/^FIELDS:/,$p' | head -40
$K explain policys.routingpolicies.eda.nokia.com.spec.statements.match.protocol 2>&1 | grep -iE "enum|values" | head -5
REMOTE

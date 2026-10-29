#!/bin/bash
# Read-only: how the EDA UI turns where-expression into the autocomplete body.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
F=/tmp/eda-ui.js
$K -n eda-system exec deploy/eda-api -- cat /app/views/assets/index-Dj3rBqf7.js > $F
grep -o '.\{300\}[^a-zA-Z]SVe[^a-zA-Z=].\{500\}' $F | grep -v 'n\[SVe\]=gC' | head -4
rm -f $F
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
FILE=/app/local-resources/core/openapiv3/eda_oas_core.eda.nokia.com_pipelineruns.json
LINE=$($K -n eda-system exec deploy/eda-appstore -c eda-appstore -- grep -n ui-render "$FILE" | head -n 1 | cut -d: -f1)
echo "line $LINE"
$K -n eda-system exec deploy/eda-appstore -c eda-appstore -- sed -n "${LINE},$((LINE+18))p" "$FILE"
REMOTE

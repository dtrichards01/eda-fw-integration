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
$K -n eda-system exec deploy/eda-appstore -c eda-appstore -- grep -o 'ui-render.:.\{0,400\}' "$FILE" | head -n 6
REMOTE

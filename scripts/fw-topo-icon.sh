#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
FILE=/app/local-resources/core/openapiv3/eda_oas_core.eda.nokia.com_topolinks.json
LINE=$($K -n eda-system exec deploy/eda-appstore -c eda-appstore -- grep -n ArrowUpCircle "$FILE" | head -n 1 | cut -d: -f1)
echo "line $LINE"
$K -n eda-system exec deploy/eda-appstore -c eda-appstore -- sed -n "$((LINE-12)),$((LINE+28))p" "$FILE"
REMOTE

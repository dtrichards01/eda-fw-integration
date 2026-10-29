#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system exec deploy/eda-appstore -c eda-appstore -- sh -c 'find /app/local-resources -iname "*oas*" -o -iname "*openapi*" | head -n 20'
echo "---- curl ----"
curl -sk -o /tmp/vnet-oas.json -w "%{http_code}\n" https://100.124.186.55/openapi/v3/apps/services.eda.nokia.com/v2 || true
head -c 200 /tmp/vnet-oas.json; echo
REMOTE

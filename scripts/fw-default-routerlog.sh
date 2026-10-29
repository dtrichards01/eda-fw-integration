#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system logs deploy/eda-ce --tail=2000 | awk 'BEGIN{IGNORECASE=1} /DefaultRouter|default router spine/{print}' | tail -n 40
echo "-- router ann --"
$K -n clab-pan-d3l get defaultrouter.routing.eda.nokia.com spine1 -o jsonpath='{.metadata.annotations.core\.eda\.nokia\.com/failed-transaction}{"\n"}{.metadata.annotations.core\.eda\.nokia\.com/running-version}{"\n"}'
REMOTE

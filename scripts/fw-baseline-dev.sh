#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- deviations --"
$K get deviations.core.eda.nokia.com -A --no-headers | head -n 40 || true
echo "-- pan deviations yaml head --"
$K -n clab-pan-d3l get deviations.core.eda.nokia.com -o yaml | awk 'NR<=160'
echo "-- recent tx --"
$K -n clab-pan-d3l get transactions.core.eda.nokia.com --sort-by=.metadata.creationTimestamp | tail -n 15 || true
REMOTE

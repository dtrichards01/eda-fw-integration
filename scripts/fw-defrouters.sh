#!/bin/bash
# Read-only: DefaultRouters in clab-pan-d3l and the fabric underlay export policy on spine1.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K get defaultrouters.routing.eda.nokia.com -o custom-columns=NAME:.metadata.name,NODE:.spec.node,DESC:.spec.description,LABELS:.metadata.labels 2>&1
echo "== spine1 underlay group export"
docker exec clab-pan-d3l-spine1 sr_cli -d "info network-instance default protocols bgp group * export-policy" < /dev/null 2>&1 | head -10
REMOTE

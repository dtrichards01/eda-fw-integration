#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- states --"
$K get defaultrouterstates.routing.eda.nokia.com -A --no-headers
echo "-- routers all ns --"
$K get defaultrouters.routing.eda.nokia.com -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,NODE:.spec.node,RID:.spec.routerID,DESC:.spec.description
echo "-- nodeconfig names --"
$K -n clab-pan-d3l get nodeconfigs.core.eda.nokia.com --no-headers | head -n 40
REMOTE

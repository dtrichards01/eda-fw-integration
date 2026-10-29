#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- api image --"
$K -n eda-system get deploy eda-api -o jsonpath='{.spec.template.spec.containers[*].name}{" "}{.spec.template.spec.containers[*].image}{"\n"}'
echo "-- all ns ui --"
$K get deploy -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image --no-headers | awk 'BEGIN{IGNORECASE=1} /ui|frontend|console|flow-ui|eda-ui/{print}'
REMOTE

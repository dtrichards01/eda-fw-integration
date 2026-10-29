#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system get svc -o custom-columns=NAME:.metadata.name,PORTS:.spec.ports[*].port,TARGET:.spec.ports[*].targetPort --no-headers | awk 'BEGIN{IGNORECASE=1} /api|ui|fe/{print}'
REMOTE

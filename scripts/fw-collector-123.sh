#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n eda-system"
$K get deploy eda-fwstatus -o jsonpath='replicas={.status.replicas} ready={.status.readyReplicas} updated={.status.updatedReplicas} image={.spec.template.spec.containers[0].image}{"\n"}'
$K get pods -l app=eda-fwstatus -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,READY:.status.containerStatuses[0].ready,IMAGE:.status.containerStatuses[0].imageID
REMOTE

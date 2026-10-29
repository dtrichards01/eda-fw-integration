#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- installer --"
$K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='version={.spec.version} result={.status.result}{"\n"}'
echo "-- pod --"
$K -n eda-system get pods -l app=eda-fwstatus -o jsonpath='{range .items[*]}{.metadata.name} {.status.phase} {.status.containerStatuses[0].imageID}{"\n"}{end}'
echo "-- firewall running --"
$K -n clab-pan-d3l get firewalls.firewall.eda.labs -o custom-columns=NAME:.metadata.name,RUN:.metadata.annotations.core\.eda\.nokia\.com/running-version,FAIL:.metadata.annotations.core\.eda\.nokia\.com/failed-transaction
echo "-- recent tx --"
$K -n clab-pan-d3l get transactions.core.eda.nokia.com --sort-by=.metadata.creationTimestamp -o custom-columns=NAME:.metadata.name,RESULT:.status.result,AGE:.metadata.creationTimestamp | tail -n 12
REMOTE

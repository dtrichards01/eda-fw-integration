#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- recent failed --"
$K -n eda-system get transactionresults.core.eda.nokia.com --sort-by=.metadata.creationTimestamp | awk 'NR==1 || /Failed/' | tail -n 15
echo "-- 4105 --"
$K -n eda-system get transactionresult.core.eda.nokia.com transaction-000004105 -o jsonpath='{.spec.applicationErrors}' ; echo
echo "-- latest name --"
name=$($K -n eda-system get transactionresults.core.eda.nokia.com --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1:].metadata.name}')
echo "$name"
$K -n eda-system get transactionresult.core.eda.nokia.com "$name" -o jsonpath='{.spec.result}{" "}{.spec.applicationErrors[*].errors}{"\n"}{.spec.inputResources[*].name}{"\n"}'
REMOTE

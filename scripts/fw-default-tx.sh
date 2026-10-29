#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- tx 4081 --"
$K -n eda-system get transactionresult.core.eda.nokia.com transaction-000004081 -o jsonpath='{.spec.applicationErrors}' ; echo
echo "-- routers --"
$K -n clab-pan-d3l get defaultrouter.routing.eda.nokia.com spine1 -o yaml | awk 'NR<=60'
echo "-- group --"
$K -n clab-pan-d3l get defaultbgpgroup.protocols.eda.nokia.com fortigate-2-underlay -o yaml | awk '/^spec:/,/^status:/'
echo "-- ce errors --"
$K -n eda-system logs deploy/eda-ce --tail=300 | awk 'BEGIN{IGNORECASE=1} /4081|spine1-fortigate|DefaultInterface|DefaultRouter|fortigate-2-underlay/{print}' | tail -n 30
REMOTE

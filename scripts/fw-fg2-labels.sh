#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- labeled --"
$K -n clab-pan-d3l get interfaces.interfaces.eda.nokia.com -l 'eda.nokia.com/vnet in (fg2-local,fg2-remote)' -o custom-columns=NAME:.metadata.name,VNET:.metadata.labels.eda\.nokia\.com/vnet,ROLE:.metadata.labels.eda\.nokia\.com/role
echo "-- spine e1-3 labels --"
$K -n clab-pan-d3l get interface.interfaces.eda.nokia.com spine1-ethernet-1-3 spine2-ethernet-1-3 -o custom-columns=NAME:.metadata.name,ROLE:.metadata.labels.eda\.nokia\.com/role,VNET:.metadata.labels.eda\.nokia\.com/vnet
echo "-- vnet children --"
$K -n clab-pan-d3l get virtualnetwork.services.eda.nokia.com fg2-local fg2-remote -o jsonpath='{range .items[*]}{.metadata.name}{" irb="}{.spec.irbInterfaces}{" routers="}{.spec.routers}{"\n"}{end}'
REMOTE

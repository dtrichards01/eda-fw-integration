#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- policies dcgw --"
$K -n clab-srl-leaf-spine-dcgw get policys.routingpolicies.eda.nokia.com
echo "-- sample --"
name=$($K -n clab-srl-leaf-spine-dcgw get policys.routingpolicies.eda.nokia.com -o jsonpath='{.items[0].metadata.name}')
echo "name=$name"
$K -n clab-srl-leaf-spine-dcgw get policys.routingpolicies.eda.nokia.com "$name" -o yaml | awk 'NR<=100'
echo "-- explain spec --"
$K explain policy.spec | head -n 30
REMOTE

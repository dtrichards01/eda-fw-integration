#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- default routers all --"
$K get defaultrouters.routing.eda.nokia.com -A
echo "-- explain defaultrouter.spec --"
$K explain defaultrouter.spec | head -n 40
echo "-- one dcgw router --"
name=$($K -n clab-srl-leaf-spine-dcgw get defaultrouters.routing.eda.nokia.com -o name | head -n 1)
echo "$name"
$K -n clab-srl-leaf-spine-dcgw get "$name" -o yaml | awk 'NR<=70'
REMOTE

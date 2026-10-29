#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- kubectl --"
kubectl -n clab-pan-d3l get firewalls.firewall.eda.labs
echo "-- latest reject --"
kubectl -n eda-system logs eda-sc-7444996ccf-qc458 --tail=30 | grep -o 'failed to add[^:]*: no leaf [^ ]*' | tail -4
REMOTE

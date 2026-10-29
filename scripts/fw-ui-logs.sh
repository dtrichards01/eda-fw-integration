#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- ce logs firewall/ui/schema --"
kubectl -n eda-system logs eda-ce-cbbcc7996-mwhpc --tail=400 | grep -Ei 'firewall|ui-default|schema' | tail -40
echo "-- manifest status --"
kubectl -n eda-system get manifest firewall.eda.labs -o jsonpath='{.status}' ; echo
echo "-- pods --"
kubectl -n eda-system get pods --no-headers | awk '{print $1,$3}'
REMOTE

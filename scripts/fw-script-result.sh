#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- today config/state script results --"
kubectl -n eda-system logs eda-ce-cbbcc7996-mwhpc --since=6h | grep -E 'Firewall|firewall' | grep -Ei 'FAILED|error|success|Executed' | tail -20
echo "-- se today --"
kubectl -n eda-system logs eda-se-84f7497b4b-9mpg2 --since=6h | grep -E 'Firewall|firewallreport' | grep -Ei 'FAILED|Executed|error' | tail -20
REMOTE

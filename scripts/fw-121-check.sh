#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- oas status field --"
kubectl -n eda-system exec eda-ce-cbbcc7996-mwhpc -- sh -c 'grep -n "\"status\"" /app/run/app-publish/firewall/openapiv3/eda_oas_firewall.eda.labs_firewallreports.json | head'
echo "-- firewalls --"
kubectl -n clab-pan-d3l get firewalls.firewall.eda.labs
echo "-- wait for a poll after install --"
sleep 45
echo "-- recent report adds --"
kubectl -n eda-system logs eda-sc-7444996ccf-qc458 --since=3m | grep firewallreport | grep -o 'no leaf [^ ]*\|failed to add\|published' | tail -8
echo "-- sc tail time --"
kubectl -n eda-system logs eda-sc-7444996ccf-qc458 --since=2m | grep firewallreport | awk -F'"ts":"' '{print $2}' | awk -F'"' '{print $1}' | tail -4
REMOTE

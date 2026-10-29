#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system exec eda-ce-cbbcc7996-mwhpc -- sh -c 'cd /app/run/app-publish && git status --short -- firewall/openapiv3/eda_oas_firewall.eda.labs_firewallreports.json && git log -1 --oneline'
echo "-- grep status in live oas --"
kubectl -n eda-system exec eda-ce-cbbcc7996-mwhpc -- sh -c 'grep -n "\"status\"" /app/run/app-publish/firewall/openapiv3/eda_oas_firewall.eda.labs_firewallreports.json | head'
REMOTE

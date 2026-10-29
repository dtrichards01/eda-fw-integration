#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- api copies --"
kubectl -n eda-system exec deploy/eda-api -- sh -c 'find / -name "*firewallreport*" -o -name "*firewall.eda.labs*" 2>/dev/null | head'
echo "-- ce git --"
kubectl -n eda-system exec eda-ce-cbbcc7996-mwhpc -- sh -c 'ls /app/run/app-publish/firewall/openapiv3'
REMOTE

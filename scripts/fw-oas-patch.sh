#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' \
  "$ROOT/firewall/openapiv3/eda_oas_firewall.eda.labs_firewallreports.json" \
  "$ROOT/firewall/crds/firewall.eda.labs_firewallreports.yaml"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/firewall/openapiv3/eda_oas_firewall.eda.labs_firewallreports.json" \
  "$ROOT/firewall/crds/firewall.eda.labs_firewallreports.yaml" \
  nokia@100.124.186.51:/tmp/
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl apply -f /tmp/firewall.eda.labs_firewallreports.yaml
kubectl -n eda-system cp /tmp/eda_oas_firewall.eda.labs_firewallreports.json \
  eda-ce-cbbcc7996-mwhpc:/app/run/app-publish/firewall/openapiv3/eda_oas_firewall.eda.labs_firewallreports.json
echo "-- ports --"
kubectl -n eda-system exec deploy/eda-api -- sh -c 'ls /proc/1/net/tcp >/dev/null; cat /proc/net/tcp | awk "NR>1 {print \$2}" | head'
REMOTE

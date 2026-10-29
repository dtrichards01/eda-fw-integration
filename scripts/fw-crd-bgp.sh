#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- crd has bgp --"
kubectl get crd firewallreports.firewall.eda.labs -o jsonpath='{.spec.versions[0].schema.openAPIV3Schema.properties.spec.properties.bgp.type}{"\n"}{.spec.versions[0].schema.openAPIV3Schema.properties.status.type}{"\n"}'
echo "-- api since install --"
kubectl -n eda-system logs deploy/eda-api --since=8m | grep -i FirewallReport | tail -10 || true
REMOTE

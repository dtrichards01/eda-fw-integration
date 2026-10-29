#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- crds --"
kubectl get crd | awk 'NR==1 || /firewall/'
echo "-- firewalls all ns --"
kubectl get firewalls.firewall.eda.labs -A
echo "-- apps mentioning firewall --"
kubectl get crd -o name | awk -F/ '{print $2}' | grep -Ei 'app|ui|schema|catalog|install' | head -40
echo "-- installer --"
kubectl -n eda-system get appinstallers.core.eda.nokia.com 2>/dev/null | head -20 || true
kubectl get appinstallers.core.eda.nokia.com -A 2>/dev/null | head -20 || true
REMOTE

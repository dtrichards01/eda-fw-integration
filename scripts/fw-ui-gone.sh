#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- crs --"
kubectl get firewalls.firewall.eda.labs,firewallinterfaces.firewall.eda.labs,firewallreports.firewall.eda.labs -A --no-headers 2>&1 | head -40
echo "-- manifest --"
kubectl -n eda-system get manifest firewall.eda.labs -o jsonpath='{.spec.gitReference}{"\n"}{.status.conditions[0].type}{" "}{.status.conditions[0].status}{" "}{.status.conditions[0].message}{"\n"}' 2>/dev/null || kubectl -n eda-system get manifest firewall.eda.labs -o yaml | head -80
echo "-- installer --"
kubectl -n eda-system get appinstaller -o custom-columns=NAME:.metadata.name,APP:.spec.app,VER:.spec.version,PHASE:.status.phase --no-headers 2>/dev/null | head
REMOTE

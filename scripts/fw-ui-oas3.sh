#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
POD=eda-ce-cbbcc7996-mwhpc
echo "-- columns --"
kubectl -n eda-system exec "$POD" -- sh -c 'grep -n "ui-default-columns" -A 20 /app/run/app-publish/firewall/openapiv3/eda_oas_firewall.eda.labs_firewalls.json'
echo "-- edactl top --"
kubectl -n eda-system exec eda-toolbox-5bc8bd58bd-fqdnp -- edactl --help
echo "-- edactl query help --"
kubectl -n eda-system exec eda-toolbox-5bc8bd58bd-fqdnp -- edactl query --help | head -40
REMOTE

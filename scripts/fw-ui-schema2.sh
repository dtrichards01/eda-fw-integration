#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
TB=eda-toolbox-5bc8bd58bd-fqdnp
echo "-- schema help --"
kubectl -n eda-system exec "$TB" -- edactl schema --help | head -40
echo "-- get firewalls --"
kubectl -n eda-system exec "$TB" -- edactl -n clab-pan-d3l get firewalls.firewall.eda.labs
echo "-- deviations field --"
kubectl -n eda-system exec "$TB" -- edactl -n clab-pan-d3l query '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall.deviations' || true
echo "-- schema path --"
kubectl -n eda-system exec "$TB" -- edactl schema .namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall | head -80
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- eql --"
kubectl -n eda-system exec eda-toolbox-5bc8bd58bd-fqdnp -- edactl -n clab-pan-d3l query -o json '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall' | head -c 1500
echo
echo "-- pull secrets --"
kubectl -n eda-system get deploy eda-ce -o jsonpath='{.spec.template.spec.imagePullSecrets}{"\n"}'
kubectl -n eda-system get crd firewallreports.firewall.eda.labs -o jsonpath='{.status.conditions[0].type}{" "}{.status.conditions[0].status}{"\n"}'
REMOTE

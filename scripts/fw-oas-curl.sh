#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system exec eda-toolbox-5bc8bd58bd-fqdnp -- sh -c 'curl -sk -o /tmp/oas.json -w "%{http_code}\n" https://eda-api.eda-system.svc/openapi/v3/apps/firewall.eda.labs/v1alpha1'
kubectl -n eda-system exec eda-toolbox-5bc8bd58bd-fqdnp -- sh -c 'head -c 400 /tmp/oas.json; echo'
REMOTE

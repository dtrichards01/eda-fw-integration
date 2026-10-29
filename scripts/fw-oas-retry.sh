#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system get deploy eda-api -o jsonpath='{.spec.template.spec.containers[0].ports}' ; echo
kubectl -n eda-system exec deploy/eda-api -- sh -c 'wget -S -O /tmp/oas.out --no-check-certificate https://127.0.0.1/openapi/v3/apps/firewall.eda.labs/v1alpha1 2>&1 | head -20 || true; wget -S -O /tmp/oas.out http://127.0.0.1:8080/openapi/v3/apps/firewall.eda.labs/v1alpha1 2>&1 | head -20 || true'
REMOTE

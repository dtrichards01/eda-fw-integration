#!/bin/bash
# Read-only: installed app version, collector image, and the app OpenAPI status.
set -u
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
bash "$ROOT/scripts/fw-app-visible.sh" > /tmp/fwvis.log 2>&1
grep -E "install-firewall|firewall.eda.labs\"|firewall CRDs|firewallinv" /tmp/fwvis.log | cut -c1-300
bash "$ROOT/scripts/fw-ui-nav.sh" > /tmp/fwnav.log 2>&1
grep -E "^-- /openapi|OpenApiGen" /tmp/fwnav.log | cut -c1-300
SSH=/tmp/k0r4_key2
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 \
  "kubectl --context admin@eda-compute-cluster -n eda-system get deploy eda-fwstatus -o jsonpath='collector={.spec.template.spec.containers[0].image}{\"\n\"}'; kubectl --context admin@eda-compute-cluster -n eda-system get manifest firewall.eda.labs -o jsonpath='app={.spec.image}{\"\n\"}'"

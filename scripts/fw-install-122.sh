#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' "$ROOT/firewall/examples/05-install-v1.2.2.yaml" "$ROOT/firewall/deploy/collector.yaml"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/firewall/examples/05-install-v1.2.2.yaml" \
  nokia@100.124.186.51:/tmp/05-install-v1.2.2.yaml
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system delete appinstaller install-firewall-eda-labs --wait=true
$K apply -f /tmp/05-install-v1.2.2.yaml
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18; do
  result=$($K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status.result}' 2>/dev/null || true)
  echo "result=${result:-pending}"
  if [ "$result" = "Completed" ] || [ "$result" = "Failed" ]; then
    break
  fi
  sleep 10
done
echo "-- manifest --"
$K -n eda-system get manifest firewall.eda.labs -o jsonpath='image={.spec.image}{"\n"}digest={.spec.appInfo.appImageDigest}{"\n"}'
echo "-- collector --"
$K -n eda-system set image deployment/eda-fwstatus fwstatus=ghcr.io/dtrichards01/private-eda-registry/fwstatus:v1.2.2
$K -n eda-system rollout status deployment/eda-fwstatus --timeout=180s
$K -n eda-system get deploy eda-fwstatus -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
if [ "$result" != "Completed" ]; then
  $K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status}{"\n"}'
  exit 1
fi
REMOTE

#!/bin/bash
# Usage: fw-install-retry.sh v1.3.6
# Recreate the AppInstaller for an already published version, then roll the collector.
set -eu
VERSION=$1
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' "$ROOT/firewall/examples/05-install-$VERSION.yaml" "$ROOT/firewall/deploy/collector.yaml"
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
scp -q -i "$SSH" -o StrictHostKeyChecking=accept-new \
  "$ROOT/firewall/examples/05-install-$VERSION.yaml" "$ROOT/firewall/deploy/collector.yaml" \
  nokia@100.124.186.51:/tmp/
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "VERSION=$VERSION bash -s" << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system delete appinstaller install-firewall-eda-labs --wait=true
$K apply -f /tmp/05-install-$VERSION.yaml
result=pending
for i in $(seq 1 18); do
  result=$($K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status.result}' 2>/dev/null || true)
  echo "result=${result:-pending}"
  if [ "$result" = "Completed" ] || [ "$result" = "Failed" ]; then
    break
  fi
  sleep 10
done
if [ "$result" != "Completed" ]; then
  $K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status}'; echo
  exit 1
fi
$K -n eda-system get manifest firewall.eda.labs -o jsonpath='image={.spec.image}{"\n"}digest={.spec.appInfo.appImageDigest}{"\n"}'
$K apply -f /tmp/collector.yaml
$K -n eda-system rollout status deploy/eda-fwstatus --timeout=180s
REMOTE
bash "$ROOT/scripts/fw-release-state.sh"

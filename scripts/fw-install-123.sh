#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' "$ROOT/firewall/examples/05-install-v1.2.3.yaml"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/firewall/examples/05-install-v1.2.3.yaml" \
  nokia@100.124.186.51:/tmp/05-install-v1.2.3.yaml
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
before=$($K -n eda-system get catalog private-catalog-eda -o jsonpath='{.status.lastRefreshTime}')
$K -n eda-system annotate catalog private-catalog-eda eda.nokia.com/refresh=v123 --overwrite
seen=0
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  now=$($K -n eda-system get catalog private-catalog-eda -o jsonpath='{.status.lastRefreshTime}')
  if $K -n eda-system logs deploy/eda-appstore -c eda-appstore --since=3m | grep -q 'firewall.eda.labs@v1.2.3'; then
    seen=1
    echo "catalog-saw v1.2.3 at $now"
    break
  fi
  echo "waiting refresh $now"
  sleep 10
done
if [ "$seen" != 1 ]; then
  echo "catalog did not list v1.2.3"
  exit 1
fi
$K -n eda-system delete appinstaller install-firewall-eda-labs --wait=true
$K apply -f /tmp/05-install-v1.2.3.yaml
result=pending
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18; do
  result=$($K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status.result}' 2>/dev/null || true)
  echo "result=${result:-pending}"
  if [ "$result" = "Completed" ] || [ "$result" = "Failed" ]; then
    break
  fi
  sleep 10
done
$K -n eda-system get manifest firewall.eda.labs -o jsonpath='image={.spec.image}{"\n"}digest={.spec.appInfo.appImageDigest}{"\n"}'
$K -n eda-system set image deployment/eda-fwstatus fwstatus=ghcr.io/dtrichards01/private-eda-registry/fwstatus:v1.2.3
$K -n eda-system rollout status deployment/eda-fwstatus --timeout=180s
$K -n eda-system get pods -l app=eda-fwstatus -o jsonpath='{range .items[*]}{.status.phase} {.status.containerStatuses[0].imageID}{"\n"}{end}'
if [ "$result" != "Completed" ]; then
  $K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status}{"\n"}'
  exit 1
fi
REMOTE

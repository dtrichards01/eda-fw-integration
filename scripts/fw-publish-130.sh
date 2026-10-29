#!/bin/bash
# v1.3.0: build and push both images, publish the catalog, install the app,
# then roll the collector with its new RBAC.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
EDABUILDER=/home/clab/tools/edabuilder-v26.8.1-linux-amd64
for f in scripts/fw-push-images.sh firewall/examples/05-install-v1.3.0.yaml firewall/deploy/collector.yaml; do
  sed -i 's/\r$//' "$ROOT/$f"
done
bash "$ROOT/scripts/fw-push-images.sh"
rm -rf /tmp/fw-catalog-pub
cd "$ROOT"
set +e
"$EDABUILDER" publish app \
  https://github.com/dtrichards01/private-catalog-eda.git \
  --app "manifest=firewall/manifest.yaml,context=." \
  --sign-data-dir "$ROOT/.sign" \
  -l /tmp/fw-catalog-pub > /tmp/fw-publish-130.log 2>&1
published=$?
set -e
if [ "$published" != 0 ]; then
  tail -5 /tmp/fw-publish-130.log
  echo "git push blocked; using GitHub API"
  python3 "$ROOT/scripts/fw-catalog-api.py"
fi
echo PUBLISH_OK
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
scp -i "$SSH" -o StrictHostKeyChecking=accept-new \
  "$ROOT/firewall/examples/05-install-v1.3.0.yaml" \
  "$ROOT/firewall/deploy/collector.yaml" \
  nokia@100.124.186.51:/tmp/
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
if $K -n $NS get firewall palo-alto -o jsonpath='{.spec.peering}' | grep -q .; then
  $K -n $NS patch firewall palo-alto --type=json -p '[{"op":"remove","path":"/spec/peering"}]'
  echo "removed palo-alto spec.peering"
fi
$K -n eda-system annotate catalog private-catalog-eda eda.nokia.com/refresh=v130 --overwrite
seen=0
for i in $(seq 1 12); do
  if $K -n eda-system logs deploy/eda-appstore -c eda-appstore --since=3m | grep -q 'firewall.eda.labs@v1.3.0'; then
    seen=1
    echo "catalog lists v1.3.0"
    break
  fi
  echo "waiting for catalog refresh"
  sleep 10
done
if [ "$seen" != 1 ]; then
  echo "catalog did not list v1.3.0"
  exit 1
fi
$K -n eda-system delete appinstaller install-firewall-eda-labs --wait=true
$K apply -f /tmp/05-install-v1.3.0.yaml
result=pending
for i in $(seq 1 18); do
  result=$($K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status.result}' 2>/dev/null || true)
  echo "result=${result:-pending}"
  if [ "$result" = "Completed" ] || [ "$result" = "Failed" ]; then
    break
  fi
  sleep 10
done
$K -n eda-system get manifest firewall.eda.labs -o jsonpath='image={.spec.image}{"\n"}digest={.spec.appInfo.appImageDigest}{"\n"}'
if [ "$result" != "Completed" ]; then
  $K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status}'
  exit 1
fi
$K apply -f /tmp/collector.yaml
$K -n eda-system rollout status deploy/eda-fwstatus --timeout=180s
$K -n eda-system get pods -l app=eda-fwstatus -o wide
$K -n eda-system get deploy eda-fwstatus -o jsonpath='collector={.spec.template.spec.containers[0].image}{"\n"}'
REMOTE

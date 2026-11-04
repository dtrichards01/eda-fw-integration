#!/bin/bash
# Usage: fw-publish.sh v1.3.1
# Build and push both images, publish the catalog, reinstall the app,
# then roll the collector with its RBAC.
set -eu
VERSION=$1
export VERSION
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
EDABUILDER=/home/clab/tools/edabuilder-v26.8.1-linux-amd64
INSTALL=firewall/examples/05-install-$VERSION.yaml
for f in scripts/fw-push-images.sh scripts/fw-catalog-api.py "$INSTALL" firewall/deploy/collector.yaml firewall/manifest.yaml; do
  sed -i 's/\r$//' "$ROOT/$f"
done
grep -q "fwstatus:$VERSION\$" "$ROOT/firewall/deploy/collector.yaml" || { echo "collector.yaml is not $VERSION"; exit 1; }
bash "$ROOT/scripts/fw-push-images.sh"
rm -rf /tmp/fw-catalog-pub
cd "$ROOT"
set +e
"$EDABUILDER" publish app \
  https://github.com/dtrichards01/private-catalog-eda.git \
  --app "manifest=firewall/manifest.yaml,context=." \
  --sign-data-dir "$ROOT/.sign" \
  -l /tmp/fw-catalog-pub > /tmp/fw-publish.log 2>&1
published=$?
set -e
if [ "$published" != 0 ]; then
  tail -5 /tmp/fw-publish.log
  echo "git push blocked; using GitHub API"
  python3 "$ROOT/scripts/fw-catalog-api.py"
fi
echo PUBLISH_OK
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
scp -i "$SSH" -o StrictHostKeyChecking=accept-new \
  "$ROOT/$INSTALL" "$ROOT/firewall/deploy/collector.yaml" \
  nokia@100.124.186.51:/tmp/
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "VERSION=$VERSION bash -s" << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system annotate catalog private-catalog-eda eda.nokia.com/refresh=$VERSION --overwrite
seen=0
for i in $(seq 1 12); do
  if $K -n eda-system logs deploy/eda-appstore -c eda-appstore --since=3m | grep -q "firewall.eda.labs@$VERSION"; then
    seen=1
    echo "catalog lists $VERSION"
    break
  fi
  echo "waiting for catalog refresh"
  sleep 10
done
if [ "$seen" != 1 ]; then
  echo "catalog did not list $VERSION"
  exit 1
fi
# The first install right after a push can fail reading a layer (unexpected EOF); a retry pulls it again.
for try in 1 2 3; do
  $K -n eda-system delete appinstaller install-firewall-eda-labs --wait=true --ignore-not-found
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
  [ "$result" = "Completed" ] && break
  $K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status.error}{"\n"}'
  sleep 20
done
$K -n eda-system get manifest firewall.eda.labs -o jsonpath='image={.spec.image}{"\n"}digest={.spec.appInfo.appImageDigest}{"\n"}'
if [ "$result" != "Completed" ]; then
  $K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status}'
  exit 1
fi
$K get crd firewallinventories.firewall.eda.labs -o name
$K apply -f /tmp/collector.yaml
$K -n eda-system rollout status deploy/eda-fwstatus --timeout=180s
$K -n eda-system get deploy eda-fwstatus -o jsonpath='collector={.spec.template.spec.containers[0].image}{"\n"}'
REMOTE

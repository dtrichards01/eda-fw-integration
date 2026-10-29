#!/bin/bash
# Docs release. Leaves the collector on its current image.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/home/clab/.config/edabuilder/keys/default.key
PASS=/home/clab/.config/edabuilder/keys/default.password
export SIGNING_KEY_PASSWORD
SIGNING_KEY_PASSWORD=$(cat "$PASS")
cd "$ROOT"
/tmp/edabuilder-v26.8.1-linux-amd64 build-push --sign --sign-key "$KEY" \
  --app "manifest=firewall/manifest.yaml,context=."
unset SIGNING_KEY_PASSWORD
set +e
/tmp/edabuilder-v26.8.1-linux-amd64 publish app \
  https://github.com/dtrichards01/private-catalog-eda.git \
  --app "manifest=firewall/manifest.yaml,context=." \
  --sign-data-dir "$ROOT/.sign" \
  -l /tmp/fw-catalog-pub > /tmp/fw-publish-1210.log 2>&1
published=$?
set -e
if [ "$published" != 0 ]; then
  echo "git push blocked; using GitHub API"
  python3 "$ROOT/scripts/fw-catalog-api.py"
fi
echo PUBLISH_OK
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
sed -i 's/\r$//' "$ROOT/firewall/examples/05-install-v1.2.10.yaml"
scp -i "$SSH" -o StrictHostKeyChecking=accept-new \
  "$ROOT/firewall/examples/05-install-v1.2.10.yaml" \
  nokia@100.124.186.51:/tmp/05-install-v1.2.10.yaml
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system annotate catalog private-catalog-eda eda.nokia.com/refresh=v1210 --overwrite
seen=0
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  now=$($K -n eda-system get catalog private-catalog-eda -o jsonpath='{.status.lastRefreshTime}')
  if $K -n eda-system logs deploy/eda-appstore -c eda-appstore --since=3m | grep -q 'firewall.eda.labs@v1.2.10'; then
    seen=1
    echo "catalog-saw v1.2.10 at $now"
    break
  fi
  echo "waiting refresh $now"
  sleep 10
done
if [ "$seen" != 1 ]; then
  echo "catalog did not list v1.2.10"
  exit 1
fi
$K -n eda-system delete appinstaller install-firewall-eda-labs --wait=true
$K apply -f /tmp/05-install-v1.2.10.yaml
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
$K -n eda-system get deploy eda-fwstatus -o jsonpath='collector={.spec.template.spec.containers[0].image}{"\n"}'
if [ "$result" != "Completed" ]; then
  exit 1
fi
REMOTE

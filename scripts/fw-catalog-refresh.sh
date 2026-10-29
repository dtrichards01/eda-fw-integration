#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
before=$($K -n eda-system get catalog private-catalog-eda -o jsonpath='{.status.lastRefreshTime}')
echo "before $before"
$K -n eda-system annotate catalog private-catalog-eda eda.nokia.com/refresh=v122 --overwrite
for i in 1 2 3 4 5 6 7 8 9 10; do
  now=$($K -n eda-system get catalog private-catalog-eda -o jsonpath='{.status.lastRefreshTime}')
  echo "refresh $now"
  if [ "$now" != "$before" ]; then
    break
  fi
  sleep 8
done
$K -n eda-system logs deploy/eda-appstore -c eda-appstore --tail=40 | awk 'BEGIN{IGNORECASE=1} /v1.2.2|refresh|firewall.eda.labs|error/{print}'
REMOTE

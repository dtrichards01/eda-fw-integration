#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- installer --"
$K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='result={.status.result}{"\n"}' 2>/dev/null || echo "installer absent"
$K -n eda-system get manifest firewall.eda.labs -o jsonpath='image={.spec.image}{"\n"}digest={.spec.appInfo.appImageDigest}{"\n"}' 2>/dev/null || echo "manifest absent"
echo "-- collector --"
$K -n eda-system get deploy eda-fwstatus -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}' 2>/dev/null || echo "collector absent"
REMOTE

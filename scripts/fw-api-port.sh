#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system get deploy eda-api -o jsonpath='{range .spec.template.spec.containers[0].ports[*]}{.containerPort}{" "}{.name}{"\n"}{end}'
echo "-- appstore app --"
$K -n eda-system exec deploy/eda-appstore -c eda-appstore -- sh -c 'ls /app | head'
REMOTE

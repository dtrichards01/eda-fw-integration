#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- git --"
$K -n eda-system exec deploy/eda-git -- sh -c 'ls /git /data /repos /var 2>/dev/null | head'
echo "-- appstore --"
$K -n eda-system exec deploy/eda-appstore -- sh -c 'ls / | head; find / -name "*virtualnetwork*.json" 2>/dev/null | head'
REMOTE

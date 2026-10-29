#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{15}\`Up\`.{0,100}\`Down\`.{0,60}" /app/views/assets/index-Dj3rBqf7.js | head -n 20'
echo "==== enum ===="
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E "Up,Down,Degraded.{0,40}|operationalState.{0,30}Up" /app/views/assets/index-Dj3rBqf7.js | head -n 20'
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{25}uiFormat.{40}" /app/views/assets/index-Dj3rBqf7.js | head -n 20'
echo "---- format status ----"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{20}format:.\`status\`.{30}" /app/views/assets/index-Dj3rBqf7.js | head'
echo "---- x-eda ----"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{15}x-eda-nokia-com.{40}" /app/views/assets/index-Dj3rBqf7.js | head'
REMOTE

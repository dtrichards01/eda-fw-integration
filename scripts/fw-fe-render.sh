#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{40}ui-render.{80}" /app/views/assets/index-Dj3rBqf7.js | head -n 10'
echo "==== presence ===="
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{30}ui-presence.{50}" /app/views/assets/index-Dj3rBqf7.js | head -n 8'
echo "==== column type ===="
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{20}jsonPath.{30}operational.{20}" /app/views/assets/index-Dj3rBqf7.js | head'
REMOTE

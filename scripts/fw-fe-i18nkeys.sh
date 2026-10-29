#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{20}i18n-keys.{80}" /app/views/assets/index-Dj3rBqf7.js | head -n 15'
echo "==== color map near Up ===="
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{10}operational-state.{40}|.{10}status-icon.{30}|uiRender:\`[a-z-]+\`" /app/views/assets/index-Dj3rBqf7.js | head -n 20'
REMOTE

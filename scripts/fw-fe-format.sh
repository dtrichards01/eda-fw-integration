#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- ui-format --"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{30}ui-format.{50}" /app/views/assets/index-Dj3rBqf7.js | head -n 15'
echo "-- operational-state --"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{40}operational-state.{60}" /app/views/assets/index-Dj3rBqf7.js | head -n 15'
echo "-- OperState component-ish --"
$K -n eda-system exec deploy/eda-api -- sh -c 'grep -o -E ".{20}operationalState ===.{40}" /app/views/assets/index-Dj3rBqf7.js | head -n 20'
REMOTE

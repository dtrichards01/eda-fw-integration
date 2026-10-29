#!/bin/bash
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed -i 's/\r$//' "$ROOT/scripts/fw-restore-addr.py"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$ROOT/scripts/fw-restore-addr.py" nokia@100.124.186.51:/tmp/fw-restore-addr.py
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
export FG_USER=$($K get secret fortigate-admin -o go-template='{{index .data "username"}}' | base64 -d | tr -d '\n')
export FG_PASS=$($K get secret fortigate-admin -o go-template='{{index .data "password"}}' | base64 -d | tr -d '\n')
python3 /tmp/fw-restore-addr.py
unset FG_USER FG_PASS
REMOTE

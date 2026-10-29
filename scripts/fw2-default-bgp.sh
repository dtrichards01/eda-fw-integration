#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- default groups --"
$K get defaultbgpgroups.protocols.eda.nokia.com -A
echo "-- default peers --"
$K get defaultbgppeers.protocols.eda.nokia.com -A
echo "-- explain peer spec --"
$K explain defaultbgppeer.spec
echo "-- explain group spec --"
$K explain defaultbgpgroup.spec | head -n 50
REMOTE

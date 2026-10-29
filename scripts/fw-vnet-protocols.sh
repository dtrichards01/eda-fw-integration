#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "==== protocols ===="
$K explain virtualnetwork.spec.protocols
echo "==== protocols.bgp ===="
$K explain virtualnetwork.spec.protocols.bgp || true
echo "==== nested ===="
$K explain virtualnetwork.spec.protocols --recursive | head -n 120
REMOTE

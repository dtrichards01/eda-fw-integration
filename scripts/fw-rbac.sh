#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' "$ROOT/firewall/deploy/collector.yaml"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$ROOT/firewall/deploy/collector.yaml" nokia@100.124.186.51:/tmp/collector.yaml
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'kubectl apply -f /tmp/collector.yaml'

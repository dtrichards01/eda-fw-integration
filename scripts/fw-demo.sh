#!/bin/bash
# Hybrid WATCH demo: bash scripts/fw-demo.sh <mode> [ip]
#   baseline | rules | associate | watch-rule | tag [ip|host] | untag [ip|host] | watch-allow | test | report | prep | all
# The hosts are the fw-demo containerlab: bash scripts/fw-demo-hosts.sh deploy
# Every step the guide does in the PAN or EDA UI, through the PAN XML API and
# kubectl. See firewall/docs/DEMO-HYBRID-WATCH.md. No secret is printed.
set -eu
MODE=${1:-report}
IP=${2:-red-1}
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key_demo
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
for f in scripts/fw-demo-remote.py firewall/examples/08-demo-associations.yaml; do
  sed 's/\r$//' "$ROOT/$f" > "/tmp/$(basename "$f")"
done
scp -q -i "$KEY" -o StrictHostKeyChecking=accept-new -o BatchMode=yes \
  /tmp/fw-demo-remote.py /tmp/08-demo-associations.yaml nokia@100.124.186.51:/tmp/
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new -o BatchMode=yes nokia@100.124.186.51 \
  "python3 -u /tmp/fw-demo-remote.py $MODE $IP"

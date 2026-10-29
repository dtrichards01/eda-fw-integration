#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
echo "-- listeners --"
sudo ss -lnt | awk '$4 ~ /:8443$|:8445$/' || true
echo "-- qemu fg --"
ps -eo args | grep qemu-system | grep -E 'fg2?\.qcow2' | grep -v grep | sed 's/ -/\n -/g' | grep -E 'file=|hostfwd|uuid|ifname' || true
REMOTE

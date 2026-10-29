#!/bin/bash
# Read-only: deployed pan-d3l topology file, the integrate command used, and the fw-image-check lab file.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
echo "===== pan-d3l.clab.yml (deployed)"
cat /home/nokia/pan-d3l/pan-d3l.clab.yml
echo "===== integrate.log head"
head -15 /home/nokia/pan-d3l/integrate.log
echo "===== deploy.log tail"
tail -5 /home/nokia/pan-d3l/deploy.log
echo "===== fw-image-check"
ls /home/nokia/fw-image-check/
REMOTE

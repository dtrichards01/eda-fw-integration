#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
echo "=== .50 ==="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
sudo find /home/ubuntu /var/lib /opt /tmp -iname '*forti*' -o -iname '*fgt*' -o -iname 'fortios*' 2>/dev/null | head -80
echo "-- fw-vms --"
sudo ls -lh /home/ubuntu/fw-vms
REMOTE
echo "=== .51 ==="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
sudo find /home/nokia /opt /tmp -iname '*forti*' -o -iname '*fgt*' -o -iname 'fortios*' 2>/dev/null | head -80
echo "-- docker images --"
docker images | awk 'NR==1 || /forti|fgt|fw/'
echo "-- fw-vms --"
ls -lh /home/nokia/fw-vms 2>/dev/null | head -40
REMOTE

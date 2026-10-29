#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
echo "=== .51 ==="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- docker nodes --"
docker ps --format '{{.Names}}' | grep pan-d3l | sort
echo "-- disk --"
df -h / | tail -1
echo "-- mem --"
free -h | head -2
REMOTE
echo "=== .50 ==="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
echo "-- disks --"
df -h / /home | tail -5
echo "-- fg files --"
sudo ls -lh /home/ubuntu/fw-vms | head -40
echo "-- qemu --"
ps -eo args | grep qemu-system | grep -v grep | head
echo "-- mem --"
free -h | head -2
REMOTE

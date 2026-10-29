#!/bin/bash
# Crash-consistent copy of the running FortiGate disk. Does not stop fg1.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
DIR=/home/ubuntu/fw-vms
if sudo qemu-img info "$DIR/fg2.qcow2" >/dev/null 2>&1; then
  echo "fg2.qcow2 already exists"
  sudo qemu-img info "$DIR/fg2.qcow2" | head -8
  exit 0
fi
sudo rm -f "$DIR/fg2.qcow2"
echo "converting"
sudo qemu-img convert -U -p -O qcow2 "$DIR/fg.qcow2" "$DIR/fg2.qcow2"
if [ ! -f "$DIR/fg2-log.qcow2" ]; then
  sudo qemu-img create -f qcow2 "$DIR/fg2-log.qcow2" 1G
fi
sudo chown ubuntu:ubuntu "$DIR/fg2.qcow2" "$DIR/fg2-log.qcow2"
sudo qemu-img info "$DIR/fg2.qcow2" | head -8
ls -lh "$DIR/fg2.qcow2" "$DIR/fg2-log.qcow2"
echo "fg1 still"
ps -eo args | grep 'fg.qcow2' | grep -v grep | head -1 | cut -c1-80
REMOTE

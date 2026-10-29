#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
echo "===== .50 ====="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
echo "-- qemu --"
ps -ef | awk '/qemu-system/ && !/awk/ {print}'
echo "-- disks --"
ls -lh /home/ubuntu/fw-vms/*qcow2 /home/ubuntu/fw-vms/*pid 2>/dev/null || true
echo "-- bridges --"
ip -br link show | awk '/br-fg|tap-fg|vx-fg|br-pan|tap-pan/'
echo "-- base tar search --"
sudo find /home/ubuntu /opt /var/tmp /tmp -name '*.tar' -o -name '*.tar.gz' -o -name 'fortios*' -o -name 'fg-base*' 2>/dev/null | head -30
REMOTE
echo "===== .51 ====="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- qemu pan --"
ps -ef | awk '/qemu-system/ && !/awk/ {print}'
echo "-- docker fw nodes --"
docker ps --format '{{.Names}} {{.Status}}' | awk '/pan-d3l|forti|client|fw-image/'
echo "-- host links --"
docker run --rm --privileged --pid=host --net=host --entrypoint chroot ghcr.io/hellt/network-multitool:latest /proc/1/root ip -br link | awk '/br-fg|br-pan|vx-fg|tap-pan|tap-fg/'
echo "-- base files --"
ls -lh /home/nokia/fw-vms/*qcow2 /home/nokia/fw_images 2>/dev/null | head -40
sudo find /home/nokia/fw-vms /home/nokia/fw_images /home/nokia -name '*.tar' -o -name '*.tar.gz' -o -name 'fg-base*' -o -name 'fortios*' 2>/dev/null | head -30
echo "-- leaf ifaces --"
for n in clab-pan-d3l-leaf1 clab-pan-d3l-leaf2; do
  echo "== $n =="
  docker exec "$n" sr_cli "info from state interface ethernet-1/{3,4,5,6,7,8} oper-state admin-state" 2>/dev/null | head -80 || true
done
REMOTE

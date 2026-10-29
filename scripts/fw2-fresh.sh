#!/bin/bash
# Replace fg2 with the factory FortiOS disk from the vrnetlab image.
# Does not stop or rewrite fg1.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
IMG=nesc-network-local.artifactory-mn-espoo3.int.net.nokia.com/vrnetlab/vr-fortigate:7.6.0

echo "=== extract factory disk on .51 ==="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "bash -s" << REMOTE
set -eu
docker rm -f fg-fresh-src >/dev/null 2>&1 || true
docker create --name fg-fresh-src "$IMG" >/dev/null
rm -f /home/nokia/fw-vms/fg2-fresh.qcow2
docker cp fg-fresh-src:/fortios-v7.6.0.qcow2 /home/nokia/fw-vms/fg2-fresh.qcow2
docker rm fg-fresh-src >/dev/null
qemu-img info /home/nokia/fw-vms/fg2-fresh.qcow2 | head -6
ls -lh /home/nokia/fw-vms/fg2-fresh.qcow2
REMOTE

echo "=== copy to .50 ==="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'cat /home/nokia/fw-vms/fg2-fresh.qcow2' \
  | ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'cat > /home/ubuntu/fw-vms/fg2-fresh.qcow2'
echo "copied $(ssh -i "$KEY" ubuntu@100.124.186.50 'ls -lh /home/ubuntu/fw-vms/fg2-fresh.qcow2')"

echo "=== restart fg2 only ==="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
DIR=/home/ubuntu/fw-vms
if [ -f "$DIR/fg2.pid" ]; then
  pid=$(sudo cat "$DIR/fg2.pid")
  if sudo kill -0 "$pid" 2>/dev/null; then
    cmd=$(sudo tr '\0' ' ' < /proc/$pid/cmdline)
    case "$cmd" in
      *fg2.qcow2*) echo "stopping fg2 $pid" ;;
      *) echo "pid $pid is not fg2"; exit 1 ;;
    esac
    sudo kill "$pid"
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
      sudo kill -0 "$pid" 2>/dev/null || break
      sleep 1
    done
    if sudo kill -0 "$pid" 2>/dev/null; then
      sudo kill -9 "$pid"
    fi
  fi
  sudo rm -f "$DIR/fg2.pid"
fi
sudo rm -f "$DIR/fg2.qcow2" "$DIR/fg2-log.qcow2"
sudo mv "$DIR/fg2-fresh.qcow2" "$DIR/fg2.qcow2"
sudo qemu-img create -f qcow2 "$DIR/fg2-log.qcow2" 1G >/dev/null
sudo chown ubuntu:ubuntu "$DIR/fg2.qcow2" "$DIR/fg2-log.qcow2"
# factory disk must not still be the clone
sudo qemu-img info "$DIR/fg2.qcow2" | head -4
bash "$DIR/start-fg2-vm.sh"
echo "-- listeners --"
sudo ss -lnt | awk '$4 ~ /:8443$|:8445$/'
ps -eo args | grep 'fg.qcow2' | grep -v fg2 | grep -v grep | grep -o 'uuid [^ ]*' || true
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
SRC=/mnt/c/Users/darrenri/Projects/eda-fw-integration/start-fg2-vm.sh
sed -i 's/\r$//' "$SRC"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$SRC" ubuntu@100.124.186.50:/home/ubuntu/fw-vms/start-fg2-vm.sh
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
sed -i 's/\r$//' /home/ubuntu/fw-vms/start-fg2-vm.sh
chmod +x /home/ubuntu/fw-vms/start-fg2-vm.sh
bash /home/ubuntu/fw-vms/start-fg2-vm.sh
echo "-- listeners --"
sudo ss -lnt | awk '$4 ~ /:8443$|:8445$/'
echo "-- fg1 uuid still --"
ps -eo args | grep 'fg.qcow2' | grep -v fg2 | grep -v grep | grep -o 'uuid [^ ]*' || true
REMOTE

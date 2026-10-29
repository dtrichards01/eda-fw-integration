#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- base image --"
qemu-img info /home/nokia/fw-vms/fg-base.qcow2
echo "-- tars --"
sudo find /home/nokia /opt /var/tmp /tmp /home/nokia/fw-vms -name '*.tar' -o -name '*.tar.gz' -o -name '*fortigate*' -o -name 'FGT*' 2>/dev/null | head -40
echo "-- image files --"
docker create --name fg-base-inspect nesc-network-local.artifactory-mn-espoo3.int.net.nokia.com/vrnetlab/vr-fortigate:7.6.0 >/dev/null
docker export fg-base-inspect | tar -t | awk '/fortios|qcow|lic|\.tar/' 
docker rm fg-base-inspect >/dev/null
REMOTE

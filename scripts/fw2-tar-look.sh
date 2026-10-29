#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- tar --"
tar -tzf /home/nokia/fw_images/fortigate-vm.tar.gz | awk 'NR<=40'
echo "-- loader --"
sed -n '1,80p' /home/nokia/fw_images/load-fw-images.sh
echo "-- base info --"
qemu-img info /home/nokia/fw-vms/fg-base.qcow2
echo "-- mgmt ips --"
docker network inspect pan-d3l --format '{{range .Containers}}{{.IPv4Address}} {{.Name}}{{"\n"}}{{end}}' | awk '/172.31.252/'
REMOTE
echo "===== .50 bridges ====="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'ip -br link | awk "/br-fg|tap-fg|vx-fg/"'

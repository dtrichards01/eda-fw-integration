#!/bin/bash
set -euo pipefail
mkdir -p /home/nokia/fw-vms
chmod 711 /home/nokia
chgrp kvm /home/nokia/fw-vms
chmod 2775 /home/nokia/fw-vms

echo STOP
docker stop -t 60 clab-fw-image-check-fg1 clab-pan-d3l-pa1

echo COPY_FG
docker cp clab-fw-image-check-fg1:/fortios-v7.6.0.qcow2 /home/nokia/fw-vms/fg-base.qcow2
docker cp clab-fw-image-check-fg1:/fortios-v7.6.0-overlay.qcow2 /home/nokia/fw-vms/fg-overlay.qcow2
docker cp clab-fw-image-check-fg1:/empty.qcow2 /home/nokia/fw-vms/fg-log.qcow2

echo COPY_PAN
docker cp clab-pan-d3l-pa1:/PA-VM-KVM-11.2.3-h3.qcow2 /home/nokia/fw-vms/pan-base.qcow2
docker cp clab-pan-d3l-pa1:/PA-VM-KVM-11.2.3-h3-overlay.qcow2 /home/nokia/fw-vms/pan-overlay.qcow2

echo CONVERT
qemu-img rebase -u -F qcow2 -b /home/nokia/fw-vms/fg-base.qcow2 /home/nokia/fw-vms/fg-overlay.qcow2
qemu-img convert -O qcow2 /home/nokia/fw-vms/fg-overlay.qcow2 /home/nokia/fw-vms/fg.qcow2
qemu-img rebase -u -F qcow2 -b /home/nokia/fw-vms/pan-base.qcow2 /home/nokia/fw-vms/pan-overlay.qcow2
qemu-img convert -O qcow2 /home/nokia/fw-vms/pan-overlay.qcow2 /home/nokia/fw-vms/pan.qcow2

chgrp kvm /home/nokia/fw-vms/*.qcow2
chmod 664 /home/nokia/fw-vms/*.qcow2
echo DISKS_DONE
qemu-img info /home/nokia/fw-vms/fg.qcow2
echo ----
qemu-img info /home/nokia/fw-vms/pan.qcow2

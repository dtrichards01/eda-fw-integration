#!/bin/bash
# FortiGate on 100.124.186.50. Do not add a default route.
# port2 is tap-fg-data on br-fg-data, VXLAN VNI 10021 to k0r4 (inside).
# port3 is tap-fg-outside on br-fg-outside, VXLAN VNI 10022 to k0r4 (outside).
# Keep UUID 2ce96ebb-5037-4b55-9c54-a9e60705816a. Do not reorder the first two NICs.
set -euo pipefail
DIR=/home/ubuntu/fw-vms

sudo ip link show br-fg-data >/dev/null 2>&1 || sudo ip link add br-fg-data type bridge
sudo ip link set br-fg-data up
sudo ip link show tap-fg-data >/dev/null 2>&1 || sudo ip tuntap add dev tap-fg-data mode tap user ubuntu
sudo ip link set tap-fg-data master br-fg-data
sudo ip link set tap-fg-data up
sudo ip link show vx-fg >/dev/null 2>&1 || sudo ip link add vx-fg type vxlan id 10021 local 100.124.186.50 remote 100.124.186.51 dstport 4789
sudo ip link set vx-fg master br-fg-data
sudo ip link set vx-fg up

sudo ip link show br-fg-outside >/dev/null 2>&1 || sudo ip link add br-fg-outside type bridge
sudo ip link set br-fg-outside up
sudo ip link show tap-fg-outside >/dev/null 2>&1 || sudo ip tuntap add dev tap-fg-outside mode tap user ubuntu
sudo ip link set tap-fg-outside master br-fg-outside
sudo ip link set tap-fg-outside up
sudo ip link show vx-fg-out >/dev/null 2>&1 || sudo ip link add vx-fg-out type vxlan id 10022 local 100.124.186.50 remote 100.124.186.51 dstport 4789
sudo ip link set vx-fg-out master br-fg-outside
sudo ip link set vx-fg-out up

if [ -f "$DIR/fg.pid" ] && sudo kill -0 "$(sudo cat "$DIR/fg.pid")" 2>/dev/null; then
  fgpid=$(sudo cat "$DIR/fg.pid")
  if ! sudo cat "/proc/${fgpid}/cmdline" | tr '\0' '\n' | grep -q tap-fg-outside; then
    echo "restarting fortigate to add port3"
    sudo kill "$fgpid"
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
      sudo kill -0 "$fgpid" 2>/dev/null || break
      sleep 1
    done
    if sudo kill -0 "$fgpid" 2>/dev/null; then
      sudo kill -9 "$fgpid"
    fi
    sudo rm -f "$DIR/fg.pid"
  fi
fi

if ! { [ -f "$DIR/fg.pid" ] && sudo kill -0 "$(sudo cat "$DIR/fg.pid")" 2>/dev/null; }; then
  sudo qemu-system-x86_64 -enable-kvm -display none -machine pc -m 2048 -cpu host -smp 2 \
    -drive if=virtio,file="$DIR/fg.qcow2" \
    -uuid 2ce96ebb-5037-4b55-9c54-a9e60705816a \
    -drive if=virtio,format=qcow2,file="$DIR/fg-log.qcow2",index=1 \
    -device virtio-net-pci,netdev=p00,mac=0C:00:4e:fc:6f:00 \
    -netdev user,id=p00,net=10.0.0.0/24,dhcpstart=10.0.0.15,hostfwd=tcp:0.0.0.0:8443-10.0.0.15:443 \
    -device virtio-net-pci,netdev=p01,mac=0C:00:33:85:fd:01 \
    -netdev tap,id=p01,ifname=tap-fg-data,script=no,downscript=no \
    -device virtio-net-pci,netdev=p02,mac=0C:00:33:85:fd:02 \
    -netdev tap,id=p02,ifname=tap-fg-outside,script=no,downscript=no \
    -daemonize -pidfile "$DIR/fg.pid"
  echo started fortigate
else
  echo fortigate already running
fi

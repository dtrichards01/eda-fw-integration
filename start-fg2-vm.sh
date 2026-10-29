#!/bin/bash
# Second FortiGate on 100.124.186.50. UI is https://100.124.186.50:8445
# EVPN firewall. port2 is the underlay interlink to spine1 (VXLAN VNI 10023).
# port3 is the underlay interlink to spine2 (VXLAN VNI 10024).
# Do not touch fg1 (UUID 2ce96ebb-5037-4b55-9c54-a9e60705816a, port 8443).
set -euo pipefail
DIR=/home/ubuntu/fw-vms

sudo ip link show br-fg2-inside >/dev/null 2>&1 || sudo ip link add br-fg2-inside type bridge
sudo ip link set br-fg2-inside up
sudo ip link show tap-fg2-data >/dev/null 2>&1 || sudo ip tuntap add dev tap-fg2-data mode tap user ubuntu
sudo ip link set tap-fg2-data master br-fg2-inside
sudo ip link set tap-fg2-data up
sudo ip link show vx-fg2 >/dev/null 2>&1 || sudo ip link add vx-fg2 type vxlan id 10023 local 100.124.186.50 remote 100.124.186.51 dstport 4789
sudo ip link set vx-fg2 master br-fg2-inside
sudo ip link set vx-fg2 up

sudo ip link show br-fg2-outside >/dev/null 2>&1 || sudo ip link add br-fg2-outside type bridge
sudo ip link set br-fg2-outside up
sudo ip link show tap-fg2-outside >/dev/null 2>&1 || sudo ip tuntap add dev tap-fg2-outside mode tap user ubuntu
sudo ip link set tap-fg2-outside master br-fg2-outside
sudo ip link set tap-fg2-outside up
sudo ip link show vx-fg2-out >/dev/null 2>&1 || sudo ip link add vx-fg2-out type vxlan id 10024 local 100.124.186.50 remote 100.124.186.51 dstport 4789
sudo ip link set vx-fg2-out master br-fg2-outside
sudo ip link set vx-fg2-out up

if ! { [ -f "$DIR/fg2.pid" ] && sudo kill -0 "$(sudo cat "$DIR/fg2.pid")" 2>/dev/null; }; then
  sudo qemu-system-x86_64 -enable-kvm -display none -machine pc -m 2048 -cpu host -smp 2 \
    -drive if=virtio,file="$DIR/fg2.qcow2" \
    -uuid c7a1e4b2-9d30-4f6a-8c15-2b6e0d4a91f3 \
    -drive if=virtio,format=qcow2,file="$DIR/fg2-log.qcow2",index=1 \
    -device virtio-net-pci,netdev=p00,mac=0C:00:4e:fc:70:00 \
    -netdev user,id=p00,net=10.0.0.0/24,dhcpstart=10.0.0.15,hostfwd=tcp:0.0.0.0:8445-10.0.0.15:443 \
    -device virtio-net-pci,netdev=p01,mac=0C:00:33:85:fe:01 \
    -netdev tap,id=p01,ifname=tap-fg2-data,script=no,downscript=no \
    -device virtio-net-pci,netdev=p02,mac=0C:00:33:85:fe:02 \
    -netdev tap,id=p02,ifname=tap-fg2-outside,script=no,downscript=no \
    -daemonize -pidfile "$DIR/fg2.pid"
  echo started fortigate-2
else
  echo fortigate-2 already running
fi

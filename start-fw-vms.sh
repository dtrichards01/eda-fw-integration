#!/bin/bash
# Host side of the firewall links on k0r4. Run before containerlab deploy:
# pan-d3l.clab.yml attaches leaf and spine ports to these bridges.
# Palo Alto runs on this host. Both FortiGates run on 100.124.186.50.
#   br-pan-inside / br-pan-outside: TAPs to the Palo Alto VM.
#   br-fg-data / br-fg-outside: VXLAN 10021 / 10022 to FortiGate 1 port2 / port3.
#   br-fg2-inside / br-fg2-outside: VXLAN 10023 / 10024 to FortiGate 2 port2 / port3.
# This script does not start either FortiGate.
set -euo pipefail
DIR=/home/nokia/fw-vms
mkdir -p "$DIR/tftp"

host() {
  docker run --rm --privileged --pid=host --net=host --entrypoint chroot \
    ghcr.io/hellt/network-multitool:latest /proc/1/root "$@"
}

ensure_bridge() {
  local br=$1
  host ip link show "$br" >/dev/null 2>&1 || host ip link add "$br" type bridge
  host ip link set "$br" up
}

ensure_tap() {
  local tap=$1 br=$2
  host ip link show "$tap" >/dev/null 2>&1 || host ip tuntap add dev "$tap" mode tap user nokia
  host ip link set "$tap" master "$br"
  host ip link set "$tap" up
}

ensure_vxlan() {
  local name=$1 vni=$2 br=$3
  host ip link show "$name" >/dev/null 2>&1 || host ip link add "$name" type vxlan id "$vni" local 100.124.186.51 remote 100.124.186.50 dstport 4789
  host ip link set "$name" master "$br"
  host ip link set "$name" up
}

for br in br-pan-inside br-pan-outside br-fg-data br-fg-outside br-fg2-inside br-fg2-outside; do
  ensure_bridge "$br"
done
ensure_vxlan vx-fg 10021 br-fg-data
ensure_vxlan vx-fg-out 10022 br-fg-outside
ensure_vxlan vx-fg2 10023 br-fg2-inside
ensure_vxlan vx-fg2-out 10024 br-fg2-outside
ensure_tap tap-pan-inside br-pan-inside
ensure_tap tap-pan-outside br-pan-outside

# UI ports move from the socat sidecars onto the VM process.
docker rm -f fw-ui-fg fw-ui-pa >/dev/null 2>&1 || true

echo fortigate runs on 100.124.186.50

if ! { [ -f "$DIR/pan.pid" ] && kill -0 "$(cat "$DIR/pan.pid")" 2>/dev/null; }; then
  qemu-system-x86_64 -enable-kvm -display none -machine pc -m 6144 -cpu qemu64 -smp 2 \
    -drive if=ide,file="$DIR/pan.qcow2" \
    -uuid aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa \
    -device pci-bridge,chassis_nr=1,id=pci.1 \
    -device virtio-net-pci,netdev=p00,mac=0C:00:5f:23:81:00 \
    -netdev user,id=p00,net=10.0.0.0/24,host=10.0.0.2,dns=10.0.0.3,dhcpstart=10.0.0.15,hostfwd=tcp:0.0.0.0:8444-10.0.0.15:443 \
    -device virtio-net-pci,netdev=p01,mac=aa:c1:ab:ef:75:ed,bus=pci.1,addr=0x2 \
    -netdev tap,id=p01,ifname=tap-pan-inside,script=no,downscript=no \
    -device virtio-net-pci,netdev=p02,mac=aa:c1:ab:1d:e1:9e,bus=pci.1,addr=0x3 \
    -netdev tap,id=p02,ifname=tap-pan-outside,script=no,downscript=no \
    -daemonize -pidfile "$DIR/pan.pid"
  echo started pan
else
  echo pan already running
fi

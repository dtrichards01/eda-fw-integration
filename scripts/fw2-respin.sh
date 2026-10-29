#!/bin/bash
# Rebuild only the second FortiGate from fortigate-vm.tar.gz and cable it.
# Does not stop fg1, Palo Alto, Talos, or the asset VMs.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed -i 's/\r$//' "$ROOT/start-fg2-vm.sh" "$ROOT/start-fw-vms.sh"

echo "== extract qcow from fortigate-vm.tar.gz =="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "docker load start $(date -Is)"
docker load -i /home/nokia/fw_images/fortigate-vm.tar.gz
img=$(docker images --format '{{.Repository}}:{{.Tag}}' | awk '/fortigate/ && !/<none>/ {print; exit}')
echo "IMAGE $img"
cid=$(docker create "$img")
docker cp "$cid:/fortios-v7.6.0.qcow2" /home/nokia/fw-vms/fg2-from-tar.qcow2
docker rm "$cid" >/dev/null
qemu-img info /home/nokia/fw-vms/fg2-from-tar.qcow2
stat -c '%n %s' /home/nokia/fw-vms/fg2-from-tar.qcow2 /home/nokia/fw-vms/fg-base.qcow2
sha256sum /home/nokia/fw-vms/fg2-from-tar.qcow2 /home/nokia/fw-vms/fg-base.qcow2
REMOTE

echo "== copy disk to .50 =="
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  nokia@100.124.186.51:/home/nokia/fw-vms/fg2-from-tar.qcow2 /tmp/fg2-base.qcow2
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  /tmp/fg2-base.qcow2 ubuntu@100.124.186.50:/tmp/fg2-base.qcow2
rm -f /tmp/fg2-base.qcow2

echo "== replace fg2 disk and start =="
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/start-fg2-vm.sh" ubuntu@100.124.186.50:/tmp/start-fg2-vm.sh
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
pid=""
fg1=""
for d in /proc/[0-9]*; do
  cmd=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null || true)
  case "$cmd" in
    *qemu-system-x86_64*fg2.qcow2*) pid=${d#/proc/} ;;
    *qemu-system-x86_64*/fg.qcow2*) fg1=${d#/proc/} ;;
  esac
done
if [ -z "$pid" ]; then
  echo "no fg2 qemu"
  exit 1
fi
cmd=$(tr '\0' ' ' < /proc/$pid/cmdline)
echo "$cmd" | grep -q 'c7a1e4b2-9d30-4f6a-8c15-2b6e0d4a91f3'
echo "$cmd" | grep -q 'fg2.qcow2'
if echo "$cmd" | grep -q '2ce96ebb'; then
  echo "refusing to stop fg1"
  exit 1
fi
echo "stopping fg2 pid $pid ; fg1 pid ${fg1}"
sudo kill "$pid"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
  sudo kill -0 "$pid" 2>/dev/null || break
  sleep 1
done
if sudo kill -0 "$pid" 2>/dev/null; then
  sudo kill -9 "$pid"
  sleep 1
fi
stamp=$(date +%Y%m%d%H%M%S)
sudo mv /home/ubuntu/fw-vms/fg2.qcow2 /home/ubuntu/fw-vms/fg2.qcow2.prev-$stamp
sudo mv /home/ubuntu/fw-vms/fg2-log.qcow2 /home/ubuntu/fw-vms/fg2-log.qcow2.prev-$stamp
sudo cp /tmp/fg2-base.qcow2 /home/ubuntu/fw-vms/fg2.qcow2
sudo qemu-img create -f qcow2 /home/ubuntu/fw-vms/fg2-log.qcow2 1G
sudo rm -f /home/ubuntu/fw-vms/fg2.pid
sudo install -m 755 /tmp/start-fg2-vm.sh /home/ubuntu/fw-vms/start-fg2-vm.sh
sudo sed -i 's/\r$//' /home/ubuntu/fw-vms/start-fg2-vm.sh
bash /home/ubuntu/fw-vms/start-fg2-vm.sh
sleep 1
newpid=""
fg1b=""
for d in /proc/[0-9]*; do
  cmd=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null || true)
  case "$cmd" in
    *qemu-system-x86_64*fg2.qcow2*) newpid=${d#/proc/} ;;
    *qemu-system-x86_64*/fg.qcow2*) fg1b=${d#/proc/} ;;
  esac
done
echo "fg2 pid $newpid"
echo "fg1 pid $fg1b"
test "$fg1" = "$fg1b"
tr '\0' ' ' < /proc/$newpid/cmdline; echo
ip -br link | awk '/br-fg2|tap-fg2|vx-fg2/'
ip -d link show vx-fg2 | awk '/vxlan id/'
ip -d link show vx-fg2-out | awk '/vxlan id/'
REMOTE

echo "== cable the containerlab side =="
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/start-fw-vms.sh" nokia@100.124.186.51:/tmp/start-fw-vms.sh
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/pan-d3l-fg2.yaml" nokia@100.124.186.51:/tmp/pan-d3l-fg2.yaml
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
sed -i 's/\r$//' /tmp/start-fw-vms.sh
install -m 755 /tmp/start-fw-vms.sh /home/nokia/fw-vms/start-fw-vms.sh
echo "leaf netdevs before"
docker exec clab-pan-d3l-leaf1 ip -br link | awk '/e1-/'
bash /home/nokia/fw-vms/start-fw-vms.sh
echo "host fg2 links"
docker run --rm --privileged --pid=host --net=host --entrypoint chroot ghcr.io/hellt/network-multitool:latest /proc/1/root ip -d link show vx-fg2 | awk '/vxlan id|vx-fg2/'
docker run --rm --privileged --pid=host --net=host --entrypoint chroot ghcr.io/hellt/network-multitool:latest /proc/1/root ip -d link show vx-fg2-out | awk '/vxlan id|vx-fg2-out/'
echo "clients"
docker ps --format '{{.Names}} {{.Status}}' | awk '/clab-pan-d3l-client/'
kubectl --context admin@eda-compute-cluster apply -f /tmp/pan-d3l-fg2.yaml
REMOTE
echo DONE

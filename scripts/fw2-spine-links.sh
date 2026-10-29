#!/bin/bash
# Move FortiGate 2 off the leaf edge and onto spine underlay ports.
# Does not change FortiGate 1 or the Palo Alto cables.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed -i 's/\r$//' "$ROOT/start-fw-vms.sh" "$ROOT/start-fg2-vm.sh"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$ROOT/start-fw-vms.sh" nokia@100.124.186.51:/tmp/start-fw-vms.sh
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$ROOT/pan-d3l-fg2.yaml" nokia@100.124.186.51:/tmp/pan-d3l-fg2.yaml
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
host() {
  docker run --rm --privileged --pid=host --net=host --entrypoint chroot \
    ghcr.io/hellt/network-multitool:latest /proc/1/root "$@"
}
drop_if() {
  local ctr=$1 ifname=$2 pid
  pid=$(docker inspect -f '{{.State.Pid}}' "$ctr" 2>/dev/null || echo 0)
  if [ "$pid" = "0" ]; then
    echo "skip $ctr"
    return 0
  fi
  if host nsenter -t "$pid" -n ip link show "$ifname" >/dev/null 2>&1; then
    host nsenter -t "$pid" -n ip link delete "$ifname"
    echo "deleted $ctr $ifname"
  else
    echo "absent $ctr $ifname"
  fi
}
echo "-- spine ports before --"
for n in clab-pan-d3l-spine1 clab-pan-d3l-spine2; do
  echo "== $n =="
  docker exec "$n" ip -br link | awk '/e1-/'
done
drop_if clab-pan-d3l-leaf1 e1-7
drop_if clab-pan-d3l-leaf1 e1-8
drop_if clab-pan-d3l-leaf2 e1-7
drop_if clab-pan-d3l-leaf2 e1-8
drop_if clab-pan-d3l-client5 eth1
drop_if clab-pan-d3l-client6 eth1
docker rm -f clab-pan-d3l-client5 clab-pan-d3l-client6 >/dev/null 2>&1 || true
sed -i 's/\r$//' /tmp/start-fw-vms.sh
install -m 755 /tmp/start-fw-vms.sh /home/nokia/fw-vms/start-fw-vms.sh
bash /home/nokia/fw-vms/start-fw-vms.sh
echo "-- spine ports after --"
for n in clab-pan-d3l-spine1 clab-pan-d3l-spine2 clab-pan-d3l-leaf1 clab-pan-d3l-leaf2; do
  echo "== $n =="
  docker exec "$n" ip -br link | awk '/e1-3@|e1-4@|e1-5@|e1-6@|e1-7@|e1-8@/'
done
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l delete interface.interfaces.eda.nokia.com leaf1-ethernet-1-7 leaf1-ethernet-1-8 leaf2-ethernet-1-7 leaf2-ethernet-1-8
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l delete virtualnetwork.services.eda.nokia.com fg2-inside fg2-outside
kubectl --context admin@eda-compute-cluster apply -f /tmp/pan-d3l-fg2.yaml
echo "-- pings --"
docker exec clab-pan-d3l-client3 ping -c 2 -W 2 10.22.0.2
docker exec clab-pan-d3l-client1 ping -c 2 -W 2 10.31.2.2
REMOTE
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$ROOT/start-fg2-vm.sh" ubuntu@100.124.186.50:/tmp/start-fg2-vm.sh
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'sudo sed -i "s/\r$//" /tmp/start-fg2-vm.sh && sudo install -m 755 /tmp/start-fg2-vm.sh /home/ubuntu/fw-vms/start-fg2-vm.sh && ip -d link show vx-fg2 | awk "/vxlan id/" && ip -d link show vx-fg2-out | awk "/vxlan id/"'

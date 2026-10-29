#!/bin/bash
# Move client5 and client6 from the old spine link subnets onto the
# FortiGate 2 service subnets, then ping the gateways and each other.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
move() {
  local ctr=clab-pan-d3l-$1 old=$2 oldroute=$3 addr=$4 route=$5 via=$6
  docker exec "$ctr" ip route del "$oldroute" 2>/dev/null || true
  docker exec "$ctr" ip addr del "$old" dev eth1 2>/dev/null || true
  docker exec "$ctr" ip addr replace "$addr" dev eth1
  docker exec "$ctr" ip route replace "$route" via "$via"
  echo "-- $1"
  docker exec "$ctr" ip -4 -o addr show dev eth1 | awk '{print $4}'
  docker exec "$ctr" ip route | grep eth1
}
move client5 10.23.0.3/24 10.24.0.0/24 10.200.0.3/24 10.201.0.0/24 10.200.0.1
move client6 10.24.0.2/24 10.23.0.0/24 10.201.0.2/24 10.200.0.0/24 10.201.0.1
p() {
  if docker exec clab-pan-d3l-$1 ping -c 3 -W 1 -q "$2" > /tmp/ping.out 2>&1; then
    echo "PASS $1 -> $2 $(grep -o '[0-9]*% packet loss' /tmp/ping.out)"
  else
    echo "FAIL $1 -> $2 $(grep -o '[0-9]*% packet loss' /tmp/ping.out)"
  fi
}
p client5 10.200.0.1
p client6 10.201.0.1
p client5 10.201.0.2
p client6 10.200.0.3
docker exec clab-pan-d3l-client5 ip neigh show dev eth1
REMOTE

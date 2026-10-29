#!/bin/bash
# Read-only: which pan-d3l containers containerlab knows about, versus those started by start-fw-vms.sh.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
echo "== containers named clab-pan-d3l-* and their containerlab label"
for c in $(docker ps -a --format '{{.Names}}' | grep -E '^clab-(pan-d3l|fw-image-check)-' | sort); do
  lab=$(docker inspect -f '{{index .Config.Labels "containerlab"}}' "$c")
  topo=$(docker inspect -f '{{index .Config.Labels "clab-topo-file"}}' "$c")
  st=$(docker inspect -f '{{.State.Status}}' "$c")
  printf "  %-34s %-8s containerlab=%s %s\n" "$c" "$st" "${lab:-none}" "$topo"
done
echo "== client links"
for c in client1 client2 client-fw client3 client4 client5 client6; do
  ctr=clab-pan-d3l-$c
  docker inspect "$ctr" >/dev/null 2>&1 || continue
  a=$(docker exec "$ctr" ip -4 -o addr show dev eth1 2>/dev/null | awk '{print $4}')
  peer=$(docker exec "$ctr" cat /sys/class/net/eth1/iflink 2>/dev/null)
  echo "  $c eth1 $a peer-ifindex $peer"
done
REMOTE

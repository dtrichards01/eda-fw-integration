#!/bin/bash
# Read-only: client3/client4 addresses and the hop-by-hop path between each firewall's clients.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
for c in client1 client2 client3 client4; do
  echo "== $c"
  docker exec clab-pan-d3l-$c ip -4 -br addr | grep -v '^lo' | sed 's/^/  /'
  docker exec clab-pan-d3l-$c ip route | grep -v '^default\|172.31.252' | sed 's/^/  /'
done
echo "== traceroute client3 -> client4 (10.22.0.2)"
docker exec clab-pan-d3l-client3 traceroute -n -w 1 -q 1 -m 4 10.22.0.2 2>&1 | sed 's/^/  /'
echo "== traceroute client1 -> client2 (10.31.2.2)"
docker exec clab-pan-d3l-client1 traceroute -n -w 1 -q 1 -m 4 10.31.2.2 2>&1 | sed 's/^/  /'
REMOTE

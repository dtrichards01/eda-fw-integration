#!/bin/bash
# Read-only: client pings through both firewalls, plus TCP 22 client1 to client2, which eda-deny-ssh-c1-c2 should drop.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
perl -pi -e 's/\r+$//' "$ROOT/scripts/fw-zone-ping.sh"
bash "$ROOT/scripts/fw-zone-ping.sh" 2>&1 | grep -E "^== client|packet loss"
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
for port in 22 80; do
  echo "== client1 -> 10.31.2.10 tcp/$port"
  docker exec clab-pan-d3l-client1 sh -c "timeout 4 bash -c '</dev/tcp/10.31.2.10/$port' 2>&1 && echo open || echo 'no connection (exit '\$?')'" 2>&1 | tail -1 | sed 's/^/  /'
done
REMOTE

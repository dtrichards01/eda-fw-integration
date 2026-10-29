#!/bin/bash
# Read-only: EDA gNMI server and TLS profile on the leaves, and eda-npp-3 log lines for leaf1.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
for n in leaf1 spine1; do
  echo "=================== $n"
  echo "-- grpc servers (name, port, tls-profile)"
  docker exec clab-pan-d3l-$n sr_cli "info system grpc-server *" 2>&1 | grep -E "grpc-server |port |tls-profile|admin-state" | head -20
  echo "-- tls profiles"
  docker exec clab-pan-d3l-$n sr_cli "info system tls" 2>&1 | grep -E "server-profile|profile " | head -10
  echo "-- listening on 57400 / 57410"
  docker exec clab-pan-d3l-$n bash -c "ss -ltn 2>/dev/null | grep -E ':5740[0-9]|:5741[0-9]'" || echo "   nothing"
  echo "-- startup config has eda grpc?"
  docker exec clab-pan-d3l-$n bash -c "grep -c 57410 /etc/opt/srlinux/config.json 2>/dev/null || echo 0"
done
echo "=================== eda-npp-3 log (leaf1, cert, tls)"
$K -n eda-system logs eda-npp-3 --since=90m 2>&1 | grep -iE "leaf1|x509|certificate|handshake|tls" | tail -25
REMOTE

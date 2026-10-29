#!/bin/bash
# Graceful FortiGate 2 power-off through the FortiOS API, then wait for its QEMU to exit.
# fg1 is never touched. Start it again with: ssh ubuntu@100.124.186.50 bash ~/start-fg2-vm.sh
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
echo "== FortiOS shutdown request"
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
U=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.username}' | base64 -d)
P=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.password}' | base64 -d)
J=$(mktemp)
B=https://100.124.186.50:8445
curl -sk --noproxy '*' -c "$J" -o /dev/null --data-urlencode "username=$U" --data-urlencode "secretkey=$P" "$B/logincheck"
unset P
CSRF=$(awk '$6 ~ /^ccsrftoken/ {print $7}' "$J" | tr -d '"' | head -1)
[ -n "$CSRF" ] || { echo " login failed"; rm -f "$J"; exit 0; }
curl -sk --noproxy '*' -m 20 -b "$J" -H "X-CSRFTOKEN: $CSRF" -H 'Content-Type: application/json' \
  -X POST "$B/api/v2/monitor/system/os/shutdown" -d '{"event_log_message":"lab pause"}' \
  | python3 -c 'import json,sys
try:
    d=json.load(sys.stdin); print(" status", d.get("status"), d.get("http_status"))
except Exception:
    print(" no json reply (box may already be going down)")' || true
rm -f "$J"
REMOTE
echo "== waiting for QEMU on .50"
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -u
DIR=/home/ubuntu/fw-vms
PID=$(sudo cat "$DIR/fg2.pid" 2>/dev/null || true)
if [ -z "$PID" ] || ! sudo kill -0 "$PID" 2>/dev/null; then
  echo " fg2 not running"
else
  for i in $(seq 1 36); do
    sudo kill -0 "$PID" 2>/dev/null || break
    sleep 5
  done
  if sudo kill -0 "$PID" 2>/dev/null; then
    grep -q c7a1e4b2-9d30-4f6a-8c15-2b6e0d4a91f3 /proc/$PID/cmdline && { echo " still running after 180s, sending SIGTERM to $PID"; sudo kill "$PID"; sleep 5; }
  else
    echo " fg2 qemu exited after ~$((i*5))s"
  fi
fi
echo "== qemu processes now"
pgrep -af qemu-system | grep -o -- '-uuid [^ ]*' | sed 's/^/ /'
REMOTE

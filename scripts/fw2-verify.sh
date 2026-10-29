#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT

echo "===== cables and existing paths ====="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- clients --"
docker exec clab-pan-d3l-client5 ip -br addr show eth1
docker exec clab-pan-d3l-client6 ip -br addr show eth1
echo "-- pings --"
docker exec clab-pan-d3l-client1 ping -c 2 -W 2 10.31.2.2 || true
docker exec clab-pan-d3l-client3 ping -c 2 -W 2 10.22.0.2 || true
echo "-- leaf ports --"
for n in clab-pan-d3l-leaf1 clab-pan-d3l-leaf2; do
  echo "== $n =="
  docker exec "$n" ip -br link | awk '/e1-4|e1-5|e1-6|e1-7|e1-8/'
  docker exec "$n" sr_cli "info from state interface ethernet-1/{4,5,6,7,8} oper-state admin-state" || true
done
echo "-- eda --"
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get interfaces.interfaces.eda.nokia.com,virtualnetworks.services.eda.nokia.com
REMOTE

echo "===== firewall hosts ====="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
fg1=""; fg2=""
for d in /proc/[0-9]*; do
  cmd=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null || true)
  case "$cmd" in
    *qemu-system-x86_64*fg2.qcow2*) fg2=${d#/proc/} ;;
    *qemu-system-x86_64*/fg.qcow2*) fg1=${d#/proc/} ;;
  esac
done
echo "fg1_pid $fg1"
echo "fg2_pid $fg2"
echo -n "fg1_uuid "; tr '\0' ' ' < /proc/$fg1/cmdline | awk '{for (i=1;i<=NF;i++) if ($i=="-uuid") print $(i+1)}'
echo -n "fg2_uuid "; tr '\0' ' ' < /proc/$fg2/cmdline | awk '{for (i=1;i<=NF;i++) if ($i=="-uuid") print $(i+1)}'
echo -n "fg1_https "; curl -sk -o /dev/null -w '%{http_code}\n' --max-time 8 https://127.0.0.1:8443/login || echo fail
ready=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18; do
  code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 8 https://127.0.0.1:8445/login || true)
  echo "fg2_https $code"
  if [ "$code" = "200" ] || [ "$code" = "302" ] || [ "$code" = "301" ]; then
    ready=1
    break
  fi
  sleep 10
done
if [ "$ready" != "1" ]; then
  echo "fg2_login skipped"
  exit 0
fi
rm -f /tmp/fg2cj
body=$(curl -sk -c /tmp/fg2cj -b /tmp/fg2cj --max-time 15 -d 'username=admin&secretkey=&ajax=1' https://127.0.0.1:8445/logincheck || true)
echo "blank_login ${body:0:1}"
if [ "${body:0:1}" != "1" ]; then
  rm -f /tmp/fg2cj
  body=$(curl -sk -c /tmp/fg2cj -b /tmp/fg2cj --max-time 15 -d 'username=admin&secretkey=admin&ajax=1' https://127.0.0.1:8445/logincheck || true)
  echo "admin_login ${body:0:1}"
fi
rm -f /tmp/fg2cj
REMOTE

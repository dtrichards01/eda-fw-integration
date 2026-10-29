#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
rm -f /tmp/fg2cj /tmp/fg2body
curl -sk -c /tmp/fg2cj -b /tmp/fg2cj --max-time 15 -o /tmp/fg2body -d 'username=admin&secretkey=&ajax=1' https://127.0.0.1:8445/logincheck || true
echo -n "blank_bytes "; wc -c < /tmp/fg2body
echo -n "blank_text "; tr -cd '[:print:]\n' < /tmp/fg2body | head -c 180; echo
echo "-- login page titles --"
curl -sk --max-time 15 https://127.0.0.1:8445/login | tr -cd '[:print:]\n' | awk 'length<200' | awk 'BEGIN{IGNORECASE=1} /password|admin|default|login/ {print}' | head -40
rm -f /tmp/fg2cj /tmp/fg2body
REMOTE
echo "===== image files ====="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
img=nesc-network-local.artifactory-mn-espoo3.int.net.nokia.com/vrnetlab/vr-fortigate:7.6.0
cid=$(docker create "$img")
docker export "$cid" | tar -t | awk 'NR<=40 || /README|readme|login|password|motd/i'
docker rm "$cid" >/dev/null
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
echo "-- default and br0 --"
ip route show default
ip -4 addr show br0 | awk '/inet / {print $2}'
echo "-- fortiguard /32 --"
for ip in 209.40.106.61 12.34.97.16 149.5.232.66 173.243.138.71 63.137.229.3 173.243.138.91 12.34.97.71 83.231.212.81; do
  ip route get "$ip" | awk '{print}'
done
echo "-- proxy env --"
env | awk -F= 'BEGIN{IGNORECASE=1} $1 ~ /proxy/ {
  val=$2
  sub(/:\/\/[^/@]*@/, "://", val)
  print $1 "=" val
}'
echo "-- proxy file hosts --"
awk 'BEGIN{IGNORECASE=1} /proxy/ {
  line=$0
  sub(/:\/\/[^/@]*@/, "://", line)
  print FILENAME ":" line
}' /etc/environment "$HOME/.bashrc" /etc/apt/apt.conf.d/* 2>/dev/null | awk 'NR<=40' || true
echo "-- fg2 login state --"
rm -f /tmp/fg2cj /tmp/fg2body
curl -sk -c /tmp/fg2cj -b /tmp/fg2cj --max-time 15 -o /tmp/fg2body -d 'username=admin&secretkey=&ajax=1' https://127.0.0.1:8445/logincheck || true
tr -cd '[:print:]' < /tmp/fg2body | head -c 120
echo
rm -f /tmp/fg2cj /tmp/fg2body
REMOTE

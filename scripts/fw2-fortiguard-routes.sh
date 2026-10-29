#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
ip route show default
ip route show 100.96.4.0/24
for ip in 209.40.106.61 12.34.97.16 149.5.232.66 173.243.138.71 63.137.229.3 173.243.138.91 12.34.97.71 83.231.212.81; do
  sudo ip route replace "$ip/32" via 100.96.4.1 dev br0
done
echo "-- after --"
ip route show default
for ip in 209.40.106.61 12.34.97.16 149.5.232.66 173.243.138.71 63.137.229.3 173.243.138.91 12.34.97.71 83.231.212.81; do
  ip route get "$ip"
done
echo "-- tcp 443 --"
for ip in 209.40.106.61 173.243.138.71 83.231.212.81; do
  issuer=$(echo | timeout 12 openssl s_client -connect "$ip:443" -servername update.fortiguard.net 2>/dev/null | awk -F= '/issuer=/ {print $NF; exit}')
  if [ -n "$issuer" ]; then
    echo "$ip tls $issuer"
  else
    echo "$ip tls none"
  fi
done
REMOTE

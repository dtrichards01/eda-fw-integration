#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
echo "=== from .51 to .50:8445 ==="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
curl -k -sS -m 10 -o /dev/null -w "from51 8445 http=%{http_code} time=%{time_total}\n" https://100.124.186.50:8445/ || echo "from51 8445 failed $?"
curl -k -sS -m 8 -o /dev/null -w "from51 8443 http=%{http_code} time=%{time_total}\n" https://100.124.186.50:8443/ || echo "from51 8443 failed $?"
REMOTE
echo "=== firewall on .50 ==="
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
echo "-- ufw --"
sudo ufw status 2>/dev/null | head -20 || true
echo "-- iptables 844 --"
sudo iptables -L INPUT -n -v | awk 'NR==1 || NR==2 || /8443|8445|dpt:844/' || true
echo "-- nft --"
sudo nft list ruleset 2>/dev/null | awk '/8443|8445|dport/' | head -40 || true
echo "-- listen addrs --"
sudo ss -lnt | awk '$4 ~ /8443|8445/'
REMOTE

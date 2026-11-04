#!/bin/bash
# Hybrid WATCH demo hosts: bash scripts/fw-demo-hosts.sh deploy|status|destroy
# Copies fw-demo-hosts.clab.yml to k0r4 ~/fw-demo and runs containerlab there.
# srl-leaf-1 is an ext-container in that lab: only the four host cables are
# created or removed, the leaf is never restarted.
set -eu
MODE=${1:-status}
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key_hosts
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed 's/\r$//' "$ROOT/fw-demo-hosts.clab.yml" > /tmp/fw-demo-hosts.clab.yml
ssh -i "$KEY" -o BatchMode=yes nokia@100.124.186.51 'mkdir -p ~/fw-demo'
scp -q -i "$KEY" -o BatchMode=yes /tmp/fw-demo-hosts.clab.yml nokia@100.124.186.51:fw-demo/
ssh -i "$KEY" -o BatchMode=yes nokia@100.124.186.51 "MODE=$MODE bash -s" <<'REMOTE'
set -u
cd ~/fw-demo
T=fw-demo-hosts.clab.yml
case "$MODE" in
deploy)
  timeout 180 containerlab deploy -t "$T" --reconfigure 2>&1 | grep -E "Created link|Executed|ERRO|WARN" ;;
destroy)
  timeout 120 containerlab destroy -t "$T" --cleanup 2>&1 | grep -E "Removed|ERRO" ;;
esac
echo "== hosts"
for n in red-1 red-2 blue-1 green-1; do
  c=fw-demo-$n
  st=$(docker inspect -f '{{.State.Status}}' "$c" 2>/dev/null || echo absent)
  ip=$(docker exec "$c" ip -4 -o addr show dev eth1 2>/dev/null | awk '{print $4}' | tr '\n' ' ')
  gw=$(docker exec "$c" ip -4 route show 10.0.0.0/8 2>/dev/null | awk '{print $3}')
  ping=$(docker exec "$c" ping -c 2 -W 1 "$gw" 2>/dev/null | grep -o "[0-9]*% packet loss")
  web=$(docker exec "$c" sh -c 'ss -ltn | grep -q ":80 " && echo web' 2>/dev/null)
  printf "  %-16s %-8s %-18s gateway %-10s %s %s\n" "$c" "$st" "$ip" "$gw" "${ping:-no ping}" "$web"
done
echo "== srl-leaf-1 e1-22..25"
docker exec srl-leaf-1 sr_cli -d "show interface brief" 2>/dev/null | grep -E "ethernet-1/2[2-5] " | awk -F'|' '{print " ",$2,$4,$7}'
REMOTE

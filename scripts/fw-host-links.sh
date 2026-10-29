#!/bin/bash
# Read-only: host addresses, routes between the servers, and the cable tunnel devices on .51 and .50.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
show() {
  echo "=================== $1"
  ssh -i "$KEY" -o StrictHostKeyChecking=accept-new "$1" 'bash -s' << 'REMOTE'
ip -4 -br addr | grep -E "100\.124\.|100\.96\." || true
echo "-- route to the other server"
ip route get 100.124.186.50 | head -1
ip route get 100.124.186.51 | head -1
echo "-- tunnels"
for v in vx-fg vx-fg-out vx-fg2 vx-fg2-out; do
  ip -d link show "$v" 2>/dev/null | awk -v v="$v" '/vxlan id/ {printf "  %s: id %s local %s remote %s dstport %s ", v, $3, $7, $5, $NF} /master/ {for(i=1;i<=NF;i++) if($i=="master") m=$(i+1)} END {}' 
  m=$(ip -o link show "$v" 2>/dev/null | grep -o 'master [^ ]*' | cut -d' ' -f2)
  [ -n "$m" ] && echo "bridge $m"
done
echo "-- bridge members"
for b in br-fg-data br-fg-outside br-fg2-inside br-fg2-outside br-pan-inside br-pan-outside; do
  members=$(ip -o link show master "$b" 2>/dev/null | awk -F': ' '{print $2}' | cut -d@ -f1 | tr '\n' ' ')
  [ -n "$members" ] && echo "  $b: $members"
done
echo "-- tap devices"
ip -o link show type tun 2>/dev/null | awk -F': ' '{print "  " $2}' | grep -E "tap-(fg|pan)" || ip tuntap show 2>/dev/null | grep -E "tap-(fg|pan)" | sed 's/^/  /'
REMOTE
}
show nokia@100.124.186.51
show ubuntu@100.124.186.50

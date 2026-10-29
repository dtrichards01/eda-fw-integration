#!/bin/bash
# Back out the VTEP address and recreate vxlan200 on port2 by hand to read the API result.
# The collector then reconciles the rest (vxlan201, addresses, BGP networks).
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
$K -n $NS patch firewallinterfaces.firewall.eda.labs fortigate-2-local --type=json \
  -p '[{"op":"remove","path":"/spec/advanced/vtepAddress"}]'
U=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.username}' | base64 -d)
P=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.password}' | base64 -d)
J=$(mktemp)
B=https://100.124.186.50:8445
curl -sk --noproxy '*' -c "$J" -o /dev/null --data-urlencode "username=$U" --data-urlencode "secretkey=$P" "$B/logincheck"
unset P
CSRF=$(awk '$6 ~ /^ccsrftoken/ {print $7}' "$J" | tr -d '"' | head -1)
req() { curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" -H 'Content-Type: application/json' -X "$1" "$B$2" ${3:+-d "$3"}; echo; }
echo "== POST vxlan200 on port2"
req POST "/api/v2/cmdb/system/vxlan?vdom=root" '{"name":"vxlan200","interface":"port2","vni":200,"evpn-id":100,"ip-version":"ipv4-unicast"}' | python3 -c 'import json,sys; d=json.load(sys.stdin); print(" status", d.get("status"), d.get("http_status"), d.get("cli_error", ""))'
req GET /logout > /dev/null || true
rm -f "$J"
REMOTE

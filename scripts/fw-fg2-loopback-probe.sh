#!/bin/bash
# Try the eda-vtep loopback create on FortiGate 2 and print the API error body.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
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
req() { curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" -H 'Content-Type: application/json' -X "$1" "$B$2" ${3:+-d "$3"}; echo; }
echo "== interface names in root (any eda-vtep or loopback?)"
req GET "/api/v2/cmdb/system/interface?vdom=root&format=name|type|vdom" | python3 -c '
import json,sys
d=json.load(sys.stdin)
print(" http", d.get("http_status"), "count", len(d.get("results",[])))
print(" ", [(r.get("name"), r.get("type")) for r in d.get("results",[]) if r.get("type") not in ("physical",)][:20])'
echo "== POST loopback with vdom query, as the collector does"
req POST "/api/v2/cmdb/system/interface?vdom=root" '{"name":"eda-vtep","vdom":"root","type":"loopback","ip":"10.252.0.2 255.255.255.255","allowaccess":"ping","status":"up"}' | cut -c1-600
get_one() { req GET "/api/v2/cmdb/system/interface/eda-vtep?vdom=root" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(" get eda-vtep http", d.get("http_status"), [(r.get("name"), r.get("type"), r.get("ip")) for r in d.get("results",[])])'; }
get_one
echo "== POST loopback via vdom=global"
req POST "/api/v2/cmdb/system/interface?vdom=global" '{"name":"eda-vtep","vdom":"root","type":"loopback","ip":"10.252.0.2 255.255.255.255","allowaccess":"ping","status":"up"}' | cut -c1-600
get_one
req GET /logout > /dev/null || true
rm -f "$J"
REMOTE

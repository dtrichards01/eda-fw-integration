#!/bin/bash
# Read-only: FortiGate BGP AS, router-id, and neighbors through the REST API.
set -eu
PORT=${1:-8443}
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "PORT=$PORT bash -s" << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
U=$($K -n clab-pan-d3l get secret fortigate-admin -o jsonpath='{.data.username}' | base64 -d)
P=$($K -n clab-pan-d3l get secret fortigate-admin -o jsonpath='{.data.password}' | base64 -d)
J=$(mktemp)
trap 'rm -f "$J"' EXIT
B=https://100.124.186.50:$PORT
curl -sk --noproxy '*' -c "$J" -o /dev/null --data-urlencode "username=$U" --data-urlencode "secretkey=$P" "$B/logincheck"
unset P
CSRF=$(awk '$6 ~ /^ccsrftoken/ {print $7}' "$J" | tr -d '"' | head -1)
curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" "$B/api/v2/cmdb/router/bgp?vdom=root" | python3 -c '
import json,sys
r=json.load(sys.stdin)["results"]
print("as", r.get("as"), "router-id", r.get("router-id"))
for n in r.get("neighbor", []):
    print("neighbor", n.get("ip"), "remote-as", n.get("remote-as"), "interface", n.get("interface"), "activate", n.get("activate"), "evpn", n.get("activate-evpn"))
for n in r.get("network", []):
    print("network", n.get("id"), n.get("prefix"))
'
curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" "$B/api/v2/monitor/router/bgp/neighbors?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", [])[:1]:
    print("monitor", json.dumps(r))
'
curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" -o /dev/null -X POST "$B/logout"
REMOTE

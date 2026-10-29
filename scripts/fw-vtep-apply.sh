#!/bin/bash
# Set the FortiGate 2 loopback VTEP, then verify the FortiGate, the leaves, and the clients.
# Usage: fw-vtep-apply.sh [check]   (check skips the patch)
set -eu
MODE=${1:-apply}
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "MODE=$MODE bash -s" << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
if [ "$MODE" = apply ]; then
  $K -n $NS patch firewallinterfaces.firewall.eda.labs fortigate-2-local --type=merge \
    -p '{"spec":{"advanced":{"vtepAddress":"10.252.0.2/32"}}}'
  echo "waiting for three 30s polls"
  sleep 100
fi
$K -n $NS get firewallinterfaces.firewall.eda.labs fortigate-2-local -o jsonpath='vtep={.spec.advanced.vtepAddress} state={.status.operationalState} msg={.status.message}{"\n"}'
$K -n $NS get firewalls.firewall.eda.labs fortigate-2 -o jsonpath='fortigate-2 health={.status.health} reason={.status.healthReason}{"\n"}'
echo "== collector warnings for fortigate-2"
$K -n eda-system logs deploy/eda-fwstatus --since=3m | grep '"fortigate-2"' | grep -E '"level":"(warn|error)"' | tail -4 | cut -c1-600
U=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.username}' | base64 -d)
P=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.password}' | base64 -d)
J=$(mktemp)
B=https://100.124.186.50:8445
curl -sk --noproxy '*' -c "$J" -o /dev/null --data-urlencode "username=$U" --data-urlencode "secretkey=$P" "$B/logincheck"
unset P
CSRF=$(awk '$6 ~ /^ccsrftoken/ {print $7}' "$J" | tr -d '"' | head -1)
get() { curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" "$B$1"; }
echo "== fg2 eda-vtep and vxlan interfaces"
get "/api/v2/cmdb/system/interface?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    if r.get("name") == "eda-vtep" or r.get("name","").startswith("vxlan"):
        print(" ", r.get("name"), r.get("type"), r.get("ip"), r.get("allowaccess"), r.get("status"))
'
echo "== fg2 vxlan sources"
get "/api/v2/cmdb/system/vxlan?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    print(" ", r.get("name"), "vni", r.get("vni"), "evpn-id", r.get("evpn-id"), "source", r.get("interface"))
'
echo "== fg2 bgp networks"
get "/api/v2/cmdb/router/bgp?vdom=root" | python3 -c '
import json,sys
d=json.load(sys.stdin).get("results", {})
d=d[0] if isinstance(d, list) else d
print(" ", [n.get("prefix") for n in d.get("network", [])])
'
echo "== fg2 BGP neighbors"
get "/api/v2/monitor/router/bgp/neighbors?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    print(" ", r.get("neighbor_ip"), r.get("state"))
'
get /logout > /dev/null || true
rm -f "$J"
q() {
  echo "== $1"
  $K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n $NS query "$2" 2>&1 | head -12
}
q "leaf route to the VTEP 10.252.0.2/32" '.namespace.node.srl.network-instance.route-table.ipv4-unicast.route fields [ route-owner, active ] where ( ipv4-prefix = "10.252.0.2/32" )'
q "leaf IMET remote VTEPs" '.namespace.node.srl.tunnel-interface.vxlan-interface.bridge-table.multicast-destinations.destination fields [ vni ]'
p() {
  if docker exec clab-pan-d3l-$1 ping -c 3 -W 1 -q "$2" > /tmp/ping.out 2>&1; then
    echo "PASS $1 -> $2 $(grep -o '[0-9]*% packet loss' /tmp/ping.out)"
  else
    echo "FAIL $1 -> $2 $(grep -o '[0-9]*% packet loss' /tmp/ping.out)"
  fi
}
echo "== client pings"
p client5 10.200.0.1
p client6 10.201.0.1
p client5 10.201.0.2
REMOTE

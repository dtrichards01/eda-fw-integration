#!/bin/bash
# FortiGate 2: advertise the VXLAN source 10.23.0.1/32 to spine1 only, so the
# leaves send VXLAN through spine1 and it lands on port2.
#   prefix-list eda-vtep-host  permit 10.23.0.1/32
#   route-map   eda-not-vtep   rule 1 deny eda-vtep-host, rule 2 permit
#   neighbor    10.24.0.254    route-map-out eda-not-vtep
#   network     10.23.0.1/32   network-import-check disable
# Usage: fw-fg2-host-route.sh [apply|check|rollback]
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
echo "== Palo Alto"
$K -n $NS get firewalls.firewall.eda.labs palo-alto -o jsonpath='palo-alto health={.status.health} reason={.status.healthReason}{"\n"}'
$K -n $NS get firewallinterfaces.firewall.eda.labs palo-alto-inside palo-alto-outside -o custom-columns=NAME:.metadata.name,CONFIGURE:.spec.configureFirewall,OBSERVED:.status.observedAddress,STATE:.status.operationalState,MSG:.status.message
U=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.username}' | base64 -d)
P=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.password}' | base64 -d)
J=$(mktemp)
B=https://100.124.186.50:8445
curl -sk --noproxy '*' -c "$J" -o /dev/null --data-urlencode "username=$U" --data-urlencode "secretkey=$P" "$B/logincheck"
unset P
CSRF=$(awk '$6 ~ /^ccsrftoken/ {print $7}' "$J" | tr -d '"' | head -1)
req() { curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" -H 'Content-Type: application/json' -X "$1" "$B$2" ${3:+-d "$3"}; echo; }
res() { python3 -c 'import json,sys; d=json.load(sys.stdin); print("  ", sys.argv[1], d.get("status"), d.get("http_status"), d.get("cli_error", "") or "")' "$1"; }
V="vdom=root"
network_id() {
  req GET "/api/v2/cmdb/router/bgp?$V" | python3 -c '
import json,sys
d=json.load(sys.stdin).get("results", {})
d=d[0] if isinstance(d, list) else d
print(next((n["id"] for n in d.get("network", []) if n.get("prefix") == "10.23.0.1 255.255.255.255"), ""))'
}
if [ "$MODE" = apply ]; then
  echo "== apply"
  req POST "/api/v2/cmdb/router/prefix-list?$V" '{"name":"eda-vtep-host","rule":[{"id":1,"action":"permit","prefix":"10.23.0.1 255.255.255.255","le":32}]}' | res prefix-list
  req POST "/api/v2/cmdb/router/route-map?$V" '{"name":"eda-not-vtep","rule":[{"id":1,"action":"deny","match-ip-address":"eda-vtep-host"},{"id":2,"action":"permit"}]}' | res route-map
  req PUT "/api/v2/cmdb/router/bgp/neighbor/10.24.0.254?$V" '{"route-map-out":"eda-not-vtep"}' | res neighbor
  if [ -z "$(network_id)" ]; then
    req POST "/api/v2/cmdb/router/bgp/network?$V" '{"prefix":"10.23.0.1 255.255.255.255","network-import-check":"disable"}' | res network
  fi
  req POST "/api/v2/monitor/router/bgp/clear-soft-out?$V" '{}' | res clear-soft-out
fi
if [ "$MODE" = rollback ]; then
  echo "== rollback"
  id=$(network_id)
  [ -n "$id" ] && req DELETE "/api/v2/cmdb/router/bgp/network/$id?$V" | res network
  req PUT "/api/v2/cmdb/router/bgp/neighbor/10.24.0.254?$V" '{"route-map-out":""}' | res neighbor
  req DELETE "/api/v2/cmdb/router/route-map/eda-not-vtep?$V" | res route-map
  req DELETE "/api/v2/cmdb/router/prefix-list/eda-vtep-host?$V" | res prefix-list
  req POST "/api/v2/monitor/router/bgp/clear-soft-out?$V" '{}' | res clear-soft-out
fi
echo "== fg2 state"
req GET "/api/v2/cmdb/router/bgp/neighbor?$V" | python3 -c '
import json,sys
for n in json.load(sys.stdin).get("results", []):
    print("  ", n.get("ip"), "route-map-out", repr(n.get("route-map-out")))'
req GET "/api/v2/cmdb/router/bgp?$V" | python3 -c '
import json,sys
d=json.load(sys.stdin).get("results", {})
d=d[0] if isinstance(d, list) else d
print("   networks", [(n.get("prefix"), n.get("network-import-check")) for n in d.get("network", [])])'
req GET "/api/v2/monitor/router/bgp/neighbors?$V" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    print("  ", r.get("neighbor_ip"), r.get("state"))'
req GET /logout > /dev/null || true
rm -f "$J"
[ "$MODE" = check ] || sleep 30
q() {
  echo "== $1"
  $K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n $NS query "$2" 2>&1 | head -10
}
q "routes to 10.23.0.1/32 (leaves and spines)" '.namespace.node.srl.network-instance.route-table.ipv4-unicast.route fields [ route-owner, active, next-hop-group ] where ( ipv4-prefix = "10.23.0.1/32" )'
q "routes to 10.23.0.0/24" '.namespace.node.srl.network-instance.route-table.ipv4-unicast.route fields [ route-owner, active, next-hop-group ] where ( ipv4-prefix = "10.23.0.0/24" )'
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
p client1 10.31.1.1
p client2 10.31.2.1
REMOTE

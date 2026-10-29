#!/bin/bash
# Read-only: does client5's traffic reach FortiGate 2 over VXLAN.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
TB="$K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n $NS query -l 100 -o json"
docker exec clab-pan-d3l-client5 ping -c 2 -W 1 -q 10.200.0.1 >/dev/null 2>&1 || true
echo "== client5 MAC"
docker exec clab-pan-d3l-client5 cat /sys/class/net/eth1/address
echo "== leaf1 fg2-local MAC table"
$TB '.namespace.node.srl.network-instance.bridge-table.mac-table.mac fields [ destination, type ]' | python3 -c '
import json,sys
rows=json.load(sys.stdin)
for r in rows:
    if r[".namespace.node.srl.network-instance.name"] in ("fg2-local","fg2-remote"):
        print(" ", r[".namespace.node.name"], r[".namespace.node.srl.network-instance.name"], r.get("address"), r.get("destination"), r.get("type"))
print("  total rows", len(rows))
'
echo "== leaf e1-7 state"
$TB '.namespace.node.srl.interface.subinterface fields [ oper-state, oper-down-reason, type ] where ( .namespace.node.srl.interface.name = "ethernet-1/7" )' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    print(" ", r[".namespace.node.name"], r.get("index"), r.get("oper-state"), r.get("oper-down-reason"), r.get("type"))
'
$TB '.namespace.node.srl.interface fields [ oper-state, vlan-tagging ] where ( name = "ethernet-1/7" )' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    print(" ", r[".namespace.node.name"], r.get("oper-state"), "vlan-tagging", r.get("vlan-tagging"))
'
$TB '.namespace.node.srl.interface.subinterface.vlan.encap.untagged where ( .namespace.node.srl.interface.name = "ethernet-1/7" )' | head -c 400; echo
U=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.username}' | base64 -d)
P=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.password}' | base64 -d)
J=$(mktemp)
B=https://100.124.186.50:8445
curl -sk --noproxy '*' -c "$J" -o /dev/null --data-urlencode "username=$U" --data-urlencode "secretkey=$P" "$B/logincheck"
unset P
CSRF=$(awk '$6 ~ /^ccsrftoken/ {print $7}' "$J" | tr -d '"' | head -1)
get() { curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" "$B$1"; }
echo "== fg2 ARP"
get "/api/v2/monitor/network/arp?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    print(" ", r.get("ip"), r.get("mac"), r.get("interface"))
'
echo "== fg2 vxlan counters"
get "/api/v2/monitor/system/interface?vdom=root&interface_name=vxlan200" | python3 -c '
import json,sys
r=json.load(sys.stdin).get("results", {})
for name,v in (r.items() if isinstance(r,dict) else []):
    print(" ", name, "rx_packets", v.get("rx_packets"), "tx_packets", v.get("tx_packets"), "link", v.get("link"))
'
for path in "/api/v2/monitor/router/bgp/paths?vdom=root" "/api/v2/monitor/system/evpn?vdom=root" "/api/v2/monitor/router/evpn?vdom=root"; do
  echo "== $path"
  get "$path" | head -c 700; echo
done
curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" -o /dev/null -X POST "$B/logout"
rm -f "$J"
REMOTE

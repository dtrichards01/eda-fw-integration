#!/bin/bash
# Read-only: FortiGate 2 routes, VXLAN, and firewall policy, plus the leaf
# client ports. Credentials stay in shell variables.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "== leaf network-instance interfaces on ethernet-1/7"
$K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n $NS query -l 200 -o json '.namespace.node.srl.network-instance.interface fields [ name ]' | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    if "1/7" in r["name"] or r[".namespace.node.srl.network-instance.name"].startswith("fg2"):
        print(" ", r[".namespace.node.name"], r[".namespace.node.srl.network-instance.name"], r["name"])
'
echo "== fg2 VNET interface selectors"
$K -n $NS get virtualnetwork fg2-local -o jsonpath='{.spec.vlans}{"\n"}' | cut -c1-400
$K -n $NS get interfaces.interfaces.eda.nokia.com -o custom-columns=NAME:.metadata.name,LABELS:.metadata.labels 2>/dev/null | grep -E "e1-7|ethernet-1-7" | cut -c1-200
U=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.username}' | base64 -d)
P=$($K -n $NS get secret fortigate-admin -o jsonpath='{.data.password}' | base64 -d)
J=$(mktemp)
B=https://100.124.186.50:8445
curl -sk --noproxy '*' -c "$J" -o /dev/null --data-urlencode "username=$U" --data-urlencode "secretkey=$P" "$B/logincheck"
unset P
CSRF=$(awk '$6 ~ /^ccsrftoken/ {print $7}' "$J" | tr -d '"' | head -1)
get() { curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" "$B$1"; }
echo "== fg2 routes to leaf VTEPs (11.0.0.x)"
get "/api/v2/monitor/router/ipv4?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    if r.get("ip_mask","").startswith(("11.","10.2","10.20")):
        print(" ", r.get("ip_mask"), r.get("type"), r.get("gateway"), r.get("interface"))
'
echo "== fg2 vxlan"
get "/api/v2/cmdb/system/vxlan?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    print(" ", r.get("name"), "vni", r.get("vni"), "evpn-id", r.get("evpn-id"), "if", r.get("interface"), "remote", r.get("remote-ip"))
'
echo "== fg2 evpn"
get "/api/v2/cmdb/system/evpn?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    print(" ", r.get("id"), "rd", r.get("rd"), "import", [x.get("route-target") for x in r.get("import-rt",[])], "export", [x.get("route-target") for x in r.get("export-rt",[])], "ip-local-learning", r.get("ip-local-learning"), "arp-suppression", r.get("arp-suppression"))
'
echo "== fg2 vxlan interface addresses"
get "/api/v2/cmdb/system/interface?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    if r.get("name","").startswith("vxlan"):
        print(" ", r.get("name"), r.get("ip"), r.get("allowaccess"), r.get("status"))
'
echo "== fg2 policies"
get "/api/v2/cmdb/firewall/policy?vdom=root" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    print(" ", r.get("policyid"), r.get("name"), [x.get("name") for x in r.get("srcintf",[])], "->", [x.get("name") for x in r.get("dstintf",[])], r.get("action"))
'
curl -sk --noproxy '*' -b "$J" -H "X-CSRFTOKEN: $CSRF" -o /dev/null -X POST "$B/logout"
rm -f "$J"
REMOTE

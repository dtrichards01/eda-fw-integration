#!/bin/bash
# FortiGate 2: put the exact 10.23.0.1/32 rule into prefix-list eda-vtep-host,
# soft-reset outbound, then read spine BGP RIB for the /32 and recheck.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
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
res() { python3 -c 'import json,sys; d=json.load(sys.stdin); print("  ", sys.argv[1], d.get("status"), d.get("http_status"), d.get("cli_error", "") or "")' "$1"; }
V="vdom=root"
show() {
  req GET "/api/v2/cmdb/router/prefix-list/eda-vtep-host?$V" | python3 -c '
import json,sys
for m in json.load(sys.stdin).get("results", []):
    print("   prefix-list", [(r.get("id"), r.get("action"), r.get("prefix"), r.get("ge"), r.get("le")) for r in m.get("rule", [])])'
}
req PUT "/api/v2/cmdb/router/prefix-list/eda-vtep-host?$V" '{"rule":[{"id":1,"action":"permit","prefix":"10.23.0.1 255.255.255.255"}]}' | res "prefix-list (mask form)"
show
if ! show | grep -q 10.23.0.1; then
  req PUT "/api/v2/cmdb/router/prefix-list/eda-vtep-host?$V" '{"rule":[{"id":1,"action":"permit","prefix":"10.23.0.1/32"}]}' | res "prefix-list (slash form)"
  show
fi
req POST "/api/v2/monitor/router/bgp/clear-soft-out?$V" '{}' | res clear-soft-out
req GET "/api/v2/monitor/router/bgp/paths?$V" | python3 -c '
import json,sys
for r in json.load(sys.stdin).get("results", []):
    if str(r.get("nlri_prefix","")).startswith("10.23.0") :
        print("   fg2 path", r.get("nlri_prefix"), r.get("nlri_prefix_len"), "learned_from", r.get("learned_from"), "next_hop", r.get("next_hop"))' 2>&1 | head -6
req GET /logout > /dev/null || true
rm -f "$J"
sleep 20
echo "== spine BGP RIB for 10.23.0.1/32"
$K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n $NS query \
  '.namespace.node.srl.network-instance.bgp-rib.afi-safi.ipv4-unicast.local-rib.route fields [ neighbor, origin-protocol, valid-route, best-route, used-route, invalid-reason ] where ( prefix = "10.23.0.1/32" )' 2>&1 | head -12
REMOTE
bash "$ROOT/scripts/fw-fg2-host-route.sh" check

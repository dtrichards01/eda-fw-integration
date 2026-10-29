#!/bin/bash
# Remove the Palo Alto NIC config the collector pushed and did not withdraw.
# Does not delete the physical ethernet interfaces or the license.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "=== annotation keys ==="
$K -n "$NS" get firewall.firewall.eda.labs palo-alto -o json | python3 -c 'import json,sys; ann=json.load(sys.stdin)["metadata"].get("annotations") or {}; print("\n".join(sorted(ann)) or "none")'
url=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.url}')
secret=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.secretRef}')
user=$( $K -n "$NS" get secret "$secret" -o jsonpath='{.data.username}' | base64 -d )
pass=$( $K -n "$NS" get secret "$secret" -o jsonpath='{.data.password}' | base64 -d )
key=$(curl -sk --max-time 20 -G "$url/api/" --data-urlencode "type=keygen" --data-urlencode "user=$user" --data-urlencode "password=$pass" | sed -n 's/.*<key>\(.*\)<\/key>.*/\1/p')
if [ -z "$key" ]; then
  echo "keygen failed"
  exit 1
fi
root="/config/devices/entry[@name='localhost.localdomain']"
call() {
  action=$1
  xpath=$2
  body=$(curl -sk --max-time 20 -G "$url/api/" \
    --data-urlencode "type=$3" \
    --data-urlencode "action=$action" \
    --data-urlencode "xpath=$xpath" \
    --data-urlencode "key=$key" \
    --data-urlencode "cmd=${4:-}")
  status=$(printf '%s' "$body" | sed -n 's/.*status="\([^"]*\)".*/\1/p')
  code=$(printf '%s' "$body" | sed -n 's/.*code="\([^"]*\)".*/\1/p')
  echo "$action $status code=${code:-none} $xpath"
}
del() { call delete "$1" config; }
del "$root/network/interface/ethernet/entry[@name='ethernet1/1']/layer3/ip/entry[@name='10.31.1.1/24']"
del "$root/network/interface/ethernet/entry[@name='ethernet1/1']/layer3/interface-management-profile"
del "$root/network/interface/ethernet/entry[@name='ethernet1/2']/layer3/ip/entry[@name='10.31.2.1/24']"
del "$root/network/interface/ethernet/entry[@name='ethernet1/2']/layer3/interface-management-profile"
del "$root/vsys/entry[@name='vsys1']/zone/entry[@name='inside']/network/layer3/member[text()='ethernet1/1']"
del "$root/vsys/entry[@name='vsys1']/zone/entry[@name='outside']/network/layer3/member[text()='ethernet1/2']"
del "$root/network/profiles/interface-management-profile/entry[@name='eda-ping']"
del "$root/network/virtual-router/entry[@name='default']/protocol/bgp/peer-group/entry[@name='eda']"
commit=$(curl -sk --max-time 30 -G "$url/api/" --data-urlencode "type=commit" --data-urlencode "cmd=<commit></commit>" --data-urlencode "key=$key")
echo "commit $(printf '%s' "$commit" | sed -n 's/.*status="\([^"]*\)".*/\1/p')"
unset pass key use
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
url=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.url}')
secret=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.secretRef}')
user=$( $K -n "$NS" get secret "$secret" -o jsonpath='{.data.username}' | base64 -d )
pass=$( $K -n "$NS" get secret "$secret" -o jsonpath='{.data.password}' | base64 -d )
key=$(curl -sk --max-time 20 -G "$url/api/" --data-urlencode "type=keygen" --data-urlencode "user=$user" --data-urlencode "password=$pass" | sed -n 's/.*<key>\(.*\)<\/key>.*/\1/p')
if [ -z "$key" ]; then echo keygen-failed; exit 1; fi
call() {
  echo "=== $4 ==="
  curl -sk --max-time 25 -G "$url/api/" \
    --data-urlencode "type=config" \
    --data-urlencode "action=$1" \
    --data-urlencode "xpath=$2" \
    --data-urlencode "element=$3" \
    --data-urlencode "key=$key" | python3 -c '
import sys,re
text=sys.stdin.read()
text=re.sub(r"<key>.*?</key>","",text)
text=re.sub(r"\s+"," ",text)
print(text[:1600])
'
}
base="/config/devices/entry[@name='localhost.localdomain']"
call get "$base/network/virtual-router/entry[@name='default']/interface" "" "vr-interfaces"
call get "$base/network/interface/ethernet/entry[@name='ethernet1/1']" "" "eth11"
call set "$base/network/virtual-router/entry[@name='default']/protocol/bgp/peer-group/entry[@name='eda']/peer/entry[@name='ethernet1-1']" "<enable>yes</enable><peer-as>65100</peer-as><peer-address><ip>10.31.1.254</ip></peer-address><local-address><interface>ethernet1/1</interface><ip>10.31.1.1/24</ip></local-address>" "peer-set"
unset pass key use
REMOTE

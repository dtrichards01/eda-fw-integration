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
echo "=== api ==="
$K api-resources | awk 'BEGIN{IGNORECASE=1} /virtualnetwork|bridgedomain|router/'
echo "=== vnet cr ==="
$K -n "$NS" get virtualnetworks.v2.services.eda.nokia.com -o name || true
url=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.url}')
secret=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.secretRef}')
user=$( $K -n "$NS" get secret "$secret" -o jsonpath='{.data.username}' | base64 -d )
pass=$( $K -n "$NS" get secret "$secret" -o jsonpath='{.data.password}' | base64 -d )
key=$(curl -sk --max-time 20 -G "$url/api/" --data-urlencode "type=keygen" --data-urlencode "user=$user" --data-urlencode "password=$pass" | sed -n 's/.*<key>\(.*\)<\/key>.*/\1/p')
if [ -z "$key" ]; then
  echo "keygen failed"
  exit 1
fi
show() {
  curl -sk --max-time 20 -G "$url/api/" \
    --data-urlencode "type=config" \
    --data-urlencode "action=$1" \
    --data-urlencode "xpath=$2" \
    --data-urlencode "element=$3" \
    --data-urlencode "key=$key" | python3 -c '
import sys,re
text=sys.stdin.read()
text=re.sub(r"<key>.*?</key>","",text)
text=re.sub(r"\s+"," ",text)
print(text[:1800])
'
}
echo "=== bgp get ==="
show get "/config/devices/entry[@name='localhost.localdomain']/network/virtual-router/entry[@name='default']/protocol/bgp" ""
echo "=== try local-as ==="
show set "/config/devices/entry[@name='localhost.localdomain']/network/virtual-router/entry[@name='default']/protocol/bgp" "<enable>yes</enable><local-as>65101</local-as><router-id>10.31.1.1</router-id><install-route>yes</install-route>"
unset pass key use
REMOTE

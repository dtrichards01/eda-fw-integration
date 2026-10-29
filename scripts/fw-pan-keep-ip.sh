#!/bin/bash
# Keep the interface IP the current collector can see, and attach eda-ping,
# so the next poll does not rewrite layer3 with an empty IP node.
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
print(text[:700])
'
}
root="/config/devices/entry[@name='localhost.localdomain']"
eth="$root/network/interface/ethernet/entry[@name='ethernet1/1']"
call set "$root/network/profiles/interface-management-profile/entry[@name='eda-ping']" "<ping>yes</ping>" "profile"
call set "$eth/layer3" "<interface-management-profile>eda-ping</interface-management-profile>" "attach"
call get "$eth/layer3" "" "layer3"
unset pass key use
REMOTE

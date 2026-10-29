#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "=== pods ==="
$K -n eda-system get pods -l app=eda-fwstatus -o jsonpath='{range .items[*]}{.metadata.name} {.status.phase} {.spec.containers[0].image}{"\n"}{end}'
echo "=== logs ==="
$K -n eda-system logs deploy/eda-fwstatus --tail=30 | python3 -c '
import sys
for line in sys.stdin:
    if "BGP" in line or "apply" in line or "\"firewall\"" in line:
        print(line.rstrip())
'
NS=clab-pan-d3l
url=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.url}')
secret=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.secretRef}')
user=$( $K -n "$NS" get secret "$secret" -o jsonpath='{.data.username}' | base64 -d )
pass=$( $K -n "$NS" get secret "$secret" -o jsonpath='{.data.password}' | base64 -d )
key=$(curl -sk --max-time 20 -G "$url/api/" --data-urlencode "type=keygen" --data-urlencode "user=$user" --data-urlencode "password=$pass" | sed -n 's/.*<key>\(.*\)<\/key>.*/\1/p')
if [ -z "$key" ]; then echo keygen-failed; exit 1; fi
echo "=== interfaces ==="
$K -n "$NS" get firewallinterface.firewall.eda.labs -o json | python3 -c '
import json,sys
data=json.load(sys.stdin)
items=data.get("items") or []
if not items:
    print("none")
for item in items:
    spec=item.get("spec") or {}
    bgp=spec.get("bgp") or {}
    st=item.get("status") or {}
    print(item["metadata"]["name"], "mode="+str(bgp.get("mode")), "local="+str(bgp.get("localAS")), "peer="+str(bgp.get("peerAS")), "ping="+str(spec.get("allowPing")), "state="+str(st.get("operationalState")), "msg="+str(st.get("message")))
'
echo "=== bgp ==="
curl -sk --max-time 20 -G "$url/api/" \
  --data-urlencode "type=config" \
  --data-urlencode "action=get" \
  --data-urlencode "xpath=/config/devices/entry[@name='localhost.localdomain']/network/virtual-router/entry[@name='default']/protocol/bgp" \
  --data-urlencode "key=$key" | python3 -c '
import sys,re
text=sys.stdin.read()
text=re.sub(r"\s+"," ",text)
for tag in ("local-as","router-id","peer-as"):
    vals=re.findall(r"<%s[^>]*>([^<]+)</%s>"%(tag,tag), text)
    print(tag, vals or "-")
peers=re.findall(r"<peer-address>.*?<ip>([^<]+)</ip>", text)
print("peers", peers or "-")
print("profile", "eda-ping" if "eda-ping" in text else "-")
'
unset pass key use
REMOTE

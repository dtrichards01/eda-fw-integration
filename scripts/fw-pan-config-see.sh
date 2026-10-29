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
echo "url_host=$(python3 - << PY
import urllib.parse
print(urllib.parse.urlparse("$url").hostname)
PY
)"
key=$(curl -sk --max-time 20 -G "$url/api/" --data-urlencode "type=keygen" --data-urlencode "user=$user" --data-urlencode "password=$pass" | sed -n 's/.*<key>\(.*\)<\/key>.*/\1/p')
if [ -z "$key" ]; then
  echo "keygen failed"
  exit 1
fi
get() {
  curl -sk --max-time 20 -G "$url/api/" \
    --data-urlencode "type=config" \
    --data-urlencode "action=get" \
    --data-urlencode "xpath=$1" \
    --data-urlencode "key=$key"
}
echo "=== ethernet ==="
get "/config/devices/entry[@name='localhost.localdomain']/network/interface/ethernet" | python3 -c '
import sys,re
text=sys.stdin.read()
text=re.sub(r"<key>.*?</key>","",text)
for name in re.findall(r"<entry name=\"(ethernet[^\"]+)\"", text):
    pass
blocks=re.findall(r"<entry name=\"(ethernet[^\"]+)\">(.*?)</entry>", text, re.S)
if not blocks:
    print(text[:1500])
for name, body in blocks:
    ips=re.findall(r"<entry name=\"([0-9.]+/[0-9]+)\"", body)
    prof=re.findall(r"<interface-management-profile>([^<]+)</interface-management-profile>", body)
    print(name, "ip="+(",".join(ips) or "-"), "profile="+(",".join(prof) or "-"))
'
echo "=== eda-ping ==="
get "/config/devices/entry[@name='localhost.localdomain']/network/profiles/interface-management-profile/entry[@name='eda-ping']" | python3 -c '
import sys,re
text=sys.stdin.read()
text=re.sub(r"<key>.*?</key>","",text)
print("present" if "eda-ping" in text and "success" in text else text[:400])
'
echo "=== zones ==="
get "/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys1']/zone" | python3 -c '
import sys,re
text=sys.stdin.read()
for name, body in re.findall(r"<entry name=\"([^\"]+)\">(.*?)</entry>", text, re.S):
    members=re.findall(r"<member>([^<]+)</member>", body)
    if members:
        print(name, ",".join(members))
'
echo "=== bgp peers ==="
get "/config/devices/entry[@name='localhost.localdomain']/network/virtual-router/entry[@name='default']/protocol/bgp/peer-group" | python3 -c '
import sys,re
text=sys.stdin.read()
text=re.sub(r"<key>.*?</key>","",text)
if "peer-group" not in text and "<entry" not in text:
    print("none")
else:
    print(re.sub(r"\s+"," ", text)[:2000])
'
unset pass key use
REMOTE

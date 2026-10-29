#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
ns=clab-pan-d3l
user=$(kubectl -n "$ns" get secret fortigate-admin -o jsonpath='{.data.username}' | base64 -d)
pass=$(kubectl -n "$ns" get secret fortigate-admin -o jsonpath='{.data.password}' | base64 -d)
url=https://100.124.186.50:8445
jar=/tmp/fg2-lic.jar
rm -f "$jar"
hdr=$(curl -k -sS -m 20 -c "$jar" -D - -o /dev/null --data-urlencode "username=$user" --data-urlencode "secretkey=$pass" --data-urlencode "ajax=1" "$url/logincheck")
token=$(awk 'BEGIN{IGNORECASE=1} /^set-cookie: ccsrftoken/{print}' <<< "$hdr" | head -1 | sed -E 's/.*ccsrftoken[^=]*=//; s/;.*//; s/"//g')
curl -k -sS -m 20 -b "$jar" -H "X-CSRFTOKEN: $token" "$url/api/v2/monitor/system/status" -o /tmp/fg2-status.json
python3 - << 'PY'
import json
doc = json.load(open("/tmp/fg2-status.json"))
info = doc.get("results") or {}
if isinstance(info, list):
    info = info[0] if info else {}
want = ("serial","serial_number","hostname","version","model","model_name","model_number","license_status")
print({k: info.get(k) for k in want if k in info})
print("keys", sorted(info)[:40])
PY
rm -f "$jar" /tmp/fg2-status.json
unset user pass token
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
rm -f /tmp/fg2cj /tmp/fg2body
curl -sk -c /tmp/fg2cj -o /tmp/fg2body --max-time 15 -d 'username=admin&secretkey=admin&ajax=1' https://127.0.0.1:8445/logincheck || true
echo -n "login "
tr -cd '[:print:]' < /tmp/fg2body | head -c 12
echo
token=$(awk 'BEGIN{FS="\t"} $6 ~ /ccsrftoken/ {gsub(/"/,"",$7); print $7; exit}' /tmp/fg2cj)
curl -sk -b /tmp/fg2cj -H "X-CSRFTOKEN: $token" --max-time 20 \
  'https://127.0.0.1:8445/api/v2/cmdb/system/interface?format=name|ip|status|allowaccess' \
  | python3 -c '
import json,sys
data=json.load(sys.stdin)
rows=data.get("results") or []
for row in rows:
    name=row.get("name","")
    if name in ("port1","port2","port3"):
        print("%s ip=%s status=%s" % (name, row.get("ip"), row.get("status")))
'
curl -sk -b /tmp/fg2cj -H "X-CSRFTOKEN: $token" --max-time 20 \
  'https://127.0.0.1:8445/api/v2/monitor/license/status' \
  | python3 -c '
import json,sys
data=json.load(sys.stdin)
results=data.get("results") or {}
for key in ("vm","forticare","status"):
    if key in results:
        val=results[key]
        if isinstance(val, dict):
            keep={k:val.get(k) for k in ("status","type","valid","expires") if k in val}
            print(key, keep or "present")
        else:
            print(key, val)
'
rm -f /tmp/fg2cj /tmp/fg2body
REMOTE

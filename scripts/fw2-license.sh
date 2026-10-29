#!/bin/bash
# Print FortiGate license identity only. Do not echo credentials.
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
probe() {
  local url=$1 label=$2
  local jar=/tmp/fg-lic-$$.jar
  rm -f "$jar"
  local body
  body=$(curl -k -sS -m 20 -c "$jar" -D - -o /tmp/fg-login-body --data-urlencode "username=$user" --data-urlencode "secretkey=$pass" --data-urlencode "ajax=1" "$url/logincheck" || true)
  local token
  token=$(awk 'BEGIN{IGNORECASE=1} /^set-cookie: ccsrftoken/{print}' <<< "$body" | head -1 | sed -E 's/.*ccsrftoken[^=]*=//; s/;.*//; s/"//g')
  if [ -z "$token" ]; then
    echo "$label login-failed"
    rm -f "$jar" /tmp/fg-login-body
    return 0
  fi
  python3 - "$url" "$token" "$jar" "$label" << 'PY'
import json, subprocess, sys
url, token, jar, label = sys.argv[1:5]
def get(path):
    raw = subprocess.check_output([
        "curl","-k","-sS","-m","20","-b",jar,
        "-H", f"X-CSRFTOKEN: {token}",
        url+path,
    ], text=True)
    try:
        return json.loads(raw)
    except Exception:
        return {"raw": raw[:300]}
status = get("/api/v2/monitor/system/status")
lic = get("/api/v2/monitor/license/status")
info = status.get("results") or {}
if isinstance(info, list):
    info = info[0] if info else {}
keep = ("serial","version","model","model_name","hostname","license_status","vm_license","license")
print(label, {k: info.get(k) for k in keep if k in info})
results = lic.get("results") or lic
if isinstance(results, dict):
    interesting = {}
    for k,v in results.items():
        if any(s in k.lower() for s in ("vm","cpu","mem","licen","serial","status")):
            interesting[k] = v
    print(label, "license-keys", json.dumps(interesting)[:1200])
else:
    print(label, "license", json.dumps(results)[:800])
PY
  rm -f "$jar" /tmp/fg-login-body
}
probe https://100.124.186.50:8443 fg1
probe https://100.124.186.50:8445 fg2
unset user pass
REMOTE

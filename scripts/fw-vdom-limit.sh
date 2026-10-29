#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
read -r FG1_USER FG1_PASS < <(ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
user=$(kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get secret fortigate-admin -o go-template='{{index .data "username"}}' | base64 -d)
pass=$(kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get secret fortigate-admin -o go-template='{{index .data "password"}}' | base64 -d)
printf '%s %s\n' "$user" "$pass"
REMOTE
)
echo "-- ping --"
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
docker exec clab-pan-d3l-client3 ping -c 2 -W 2 10.22.0.2 || true
docker exec clab-pan-d3l-client1 ping -c 2 -W 2 10.31.2.2 || true
REMOTE
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 "FG1_USER=$(printf %q "$FG1_USER") FG1_PASS=$(printf %q "$FG1_PASS") FG2_USER=admin FG2_PASS=admin bash -s" << 'REMOTE'
set -eu
python3 - << 'PY'
import json, os, ssl, urllib.error, urllib.parse, urllib.request, http.cookiejar
ctx = ssl._create_unverified_context()

def login(base, user, password):
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx), urllib.request.HTTPCookieProcessor(jar))
    data = urllib.parse.urlencode({"username": user, "secretkey": password, "ajax": "1"}).encode()
    raw = opener.open(urllib.request.Request(base + "/logincheck", data=data), timeout=20).read().decode("utf-8", "replace")
    token = ""
    for c in jar:
        if c.name.startswith("ccsrftoken"):
            token = c.value.strip('"')
    return opener, token, raw[:1]

def get(opener, token, url):
    req = urllib.request.Request(url)
    req.add_header("X-CSRFTOKEN", token)
    return json.load(opener.open(req, timeout=30))

def walk(name, obj, prefix=""):
    if isinstance(obj, dict):
        for k, v in obj.items():
            path = prefix + "." + k if prefix else k
            if "vdom" in k.lower() or k in ("status", "type", "valid"):
                if not isinstance(v, (dict, list)):
                    print("%s %s %s" % (name, path, v))
            walk(name, v, path)
    elif isinstance(obj, list) and obj and isinstance(obj[0], dict):
        for i, row in enumerate(obj[:8]):
            walk(name, row, "%s[%s]" % (prefix, i))

for name, base, user, password in (
    ("fg1", "https://127.0.0.1:8443", os.environ["FG1_USER"], os.environ["FG1_PASS"]),
    ("fg2", "https://127.0.0.1:8445", os.environ["FG2_USER"], os.environ["FG2_PASS"]),
):
    opener, token, flag = login(base, user, password)
    print("%s login %s" % (name, flag))
    doc = get(opener, token, base + "/api/v2/monitor/license/status")
    walk(name, doc.get("results") or {})
PY
REMOTE

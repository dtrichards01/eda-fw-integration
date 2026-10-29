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
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 "FG1_USER=$(printf %q "$FG1_USER") FG1_PASS=$(printf %q "$FG1_PASS") FG2_USER=admin FG2_PASS=admin bash -s" << 'REMOTE'
set -eu
python3 - << 'PY'
import json, os, ssl, urllib.error, urllib.parse, urllib.request, http.cookiejar
ctx = ssl._create_unverified_context()

def login(base, user, password):
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx), urllib.request.HTTPCookieProcessor(jar))
    data = urllib.parse.urlencode({"username": user, "secretkey": password, "ajax": "1"}).encode()
    opener.open(urllib.request.Request(base + "/logincheck", data=data), timeout=20).read()
    token = ""
    for c in jar:
        if c.name.startswith("ccsrftoken"):
            token = c.value.strip('"')
    return opener, token

def call(opener, token, method, url, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("X-CSRFTOKEN", token)
    if body is not None:
        req.add_header("Content-Type", "application/json")
    try:
        resp = opener.open(req, timeout=30)
        text = resp.read().decode("utf-8", "replace")
        code = resp.status
    except urllib.error.HTTPError as exc:
        text = exc.read().decode("utf-8", "replace")
        code = exc.code
    return code, text

def names(text):
    rows = json.loads(text).get("results") or []
    if isinstance(rows, dict):
        return [rows.get("name")]
    return [row.get("name") for row in rows]

for name, base, user, password in (
    ("fg1", "https://127.0.0.1:8443", os.environ["FG1_USER"], os.environ["FG1_PASS"]),
    ("fg2", "https://127.0.0.1:8445", os.environ["FG2_USER"], os.environ["FG2_PASS"]),
):
    opener, token = login(base, user, password)
    code, text = call(opener, token, "GET", base + "/api/v2/monitor/license/status")
    vdom = (json.loads(text).get("results") or {}).get("vdom")
    print("%s license-vdom %s" % (name, json.dumps(vdom)))
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/vdom?scope=global")
    have = names(text)
    print("%s global-vdoms %s" % (name, ",".join(x or "" for x in have)))
    if "service" not in have:
        code, text = call(opener, token, "POST", base + "/api/v2/cmdb/system/vdom?scope=global", {"name": "service"})
        try:
            doc = json.loads(text)
            msg = {k: doc.get(k) for k in ("status", "http_status", "error", "cli_error") if k in doc}
        except Exception:
            msg = text[:160]
        print("%s create %s %s" % (name, code, json.dumps(msg)[:300]))
        code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/vdom?scope=global")
        print("%s global-vdoms %s" % (name, ",".join(x or "" for x in names(text))))
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/interface?vdom=root")
    for row in json.loads(text).get("results") or []:
        if row.get("name") in ("port1", "port2", "port3"):
            print("%s %s vdom=%s ip=%s status=%s" % (name, row.get("name"), row.get("vdom"), row.get("ip"), row.get("status")))
PY
REMOTE

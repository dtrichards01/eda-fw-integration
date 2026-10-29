#!/bin/bash
# Enable multi-vdom on both FortiGates. Does not move interfaces out of root.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT

read -r FG1_USER FG1_PASS < <(ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
keys=$(kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get secret fortigate-admin -o go-template='{{range $k,$v := .data}}{{$k}} {{end}}')
echo "secret-keys $keys" >&2
user=$(kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get secret fortigate-admin -o go-template='{{index .data "username"}}' | base64 -d)
pass=$(kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get secret fortigate-admin -o go-template='{{index .data "password"}}' | base64 -d)
printf '%s %s\n' "$user" "$pass"
REMOTE
)

export FG1_USER FG1_PASS
export FG2_USER=admin
export FG2_PASS=admin

ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 "FG1_USER=$(printf %q "$FG1_USER") FG1_PASS=$(printf %q "$FG1_PASS") FG2_USER=admin FG2_PASS=admin bash -s" << 'REMOTE'
set -eu
python3 - << 'PY'
import json, os, ssl, urllib.error, urllib.parse, urllib.request, http.cookiejar

ctx = ssl._create_unverified_context()

def login(base, user, password):
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(
        urllib.request.HTTPSHandler(context=ctx),
        urllib.request.HTTPCookieProcessor(jar),
    )
    data = urllib.parse.urlencode({"username": user, "secretkey": password, "ajax": "1"}).encode()
    req = urllib.request.Request(base + "/logincheck", data=data)
    raw = opener.open(req, timeout=20).read().decode("utf-8", "replace")
    token = ""
    for c in jar:
        if c.name.startswith("ccsrftoken"):
            token = c.value.strip('"')
    return opener, token, raw[:1]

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

def show(name, base, user, password):
    opener, token, flag = login(base, user, password)
    print("%s login %s csrf %s" % (name, flag, "yes" if token else "no"))
    if not token:
        return
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/global")
    doc = json.loads(text)
    results = doc.get("results") or {}
    print("%s vdom-mode %s hostname %s" % (name, results.get("vdom-mode"), results.get("hostname")))
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/vdom")
    try:
        names = [row.get("name") for row in (json.loads(text).get("results") or [])]
    except Exception:
        names = ["unreadable"]
    print("%s vdoms %s" % (name, ",".join(names)))

show("fg1", "https://127.0.0.1:8443", os.environ["FG1_USER"], os.environ["FG1_PASS"])
show("fg2", "https://127.0.0.1:8445", os.environ["FG2_USER"], os.environ["FG2_PASS"])
PY
REMOTE

#!/bin/bash
# Turn on multi-vdom. Interfaces stay in root. Creates an empty service VDOM.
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
import json, os, ssl, time, urllib.error, urllib.parse, urllib.request, http.cookiejar

ctx = ssl._create_unverified_context()

def login(base, user, password):
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(
        urllib.request.HTTPSHandler(context=ctx),
        urllib.request.HTTPCookieProcessor(jar),
    )
    data = urllib.parse.urlencode({"username": user, "secretkey": password, "ajax": "1"}).encode()
    req = urllib.request.Request(base + "/logincheck", data=data)
    try:
        raw = opener.open(req, timeout=15).read().decode("utf-8", "replace")
    except Exception as exc:
        return None, "", "down"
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
        resp = opener.open(req, timeout=40)
        text = resp.read().decode("utf-8", "replace")
        code = resp.status
    except urllib.error.HTTPError as exc:
        text = exc.read().decode("utf-8", "replace")
        code = exc.code
    return code, text

def brief(text):
    try:
        doc = json.loads(text)
    except Exception:
        return text[:120].replace("\n", " ")
    keep = {k: doc.get(k) for k in ("status", "http_status", "error", "cli_error") if k in doc}
    return json.dumps(keep)[:240]

def global_mode(opener, token, base):
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/global")
    doc = json.loads(text)
    return doc.get("results") or {}

def enable(name, base, user, password):
    opener, token, flag = login(base, user, password)
    print("%s login %s" % (name, flag))
    if not token:
        return
    current = global_mode(opener, token, base)
    mode = current.get("vdom-mode")
    print("%s before %s" % (name, mode))
    if mode == "multi-vdom":
        return
    current["vdom-mode"] = "multi-vdom"
    try:
        code, text = call(opener, token, "PUT", base + "/api/v2/cmdb/system/global", current)
        print("%s put %s %s" % (name, code, brief(text)))
    except Exception as exc:
        print("%s put disconnected %s" % (name, type(exc).__name__))

boxes = [
    ("fg2", "https://127.0.0.1:8445", os.environ["FG2_USER"], os.environ["FG2_PASS"]),
    ("fg1", "https://127.0.0.1:8443", os.environ["FG1_USER"], os.environ["FG1_PASS"]),
]
for item in boxes:
    enable(*item)

print("waiting for reboot")
deadline = time.time() + 420
ready = {name: False for name, *_ in boxes}
while time.time() < deadline and not all(ready.values()):
    time.sleep(15)
    for name, base, user, password in boxes:
        if ready[name]:
            continue
        opener, token, flag = login(base, user, password)
        if not token:
            print("%s still %s" % (name, flag))
            continue
        mode = global_mode(opener, token, base).get("vdom-mode")
        print("%s after %s" % (name, mode))
        if mode == "multi-vdom":
            ready[name] = True

for name, base, user, password in boxes:
    opener, token, flag = login(base, user, password)
    if not token:
        print("%s final login %s" % (name, flag))
        continue
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/vdom")
    names = [row.get("name") for row in (json.loads(text).get("results") or [])]
    print("%s vdoms %s" % (name, ",".join(names)))
    if "service" not in names:
        code, text = call(opener, token, "POST", base + "/api/v2/cmdb/system/vdom", {"name": "service"})
        print("%s create-service %s %s" % (name, code, brief(text)))
        code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/vdom")
        names = [row.get("name") for row in (json.loads(text).get("results") or [])]
        print("%s vdoms %s" % (name, ",".join(names)))
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/interface")
    for row in json.loads(text).get("results") or []:
        if row.get("name") in ("port1", "port2", "port3"):
            print("%s %s vdom=%s ip=%s status=%s" % (name, row.get("name"), row.get("vdom"), row.get("ip"), row.get("status")))
PY
REMOTE

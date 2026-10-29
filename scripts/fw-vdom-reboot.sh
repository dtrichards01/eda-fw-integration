#!/bin/bash
# Reboot both FortiGates so the VDOM table grows to the license maximum, then add service.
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
    opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx), urllib.request.HTTPCookieProcessor(jar))
    data = urllib.parse.urlencode({"username": user, "secretkey": password, "ajax": "1"}).encode()
    try:
        raw = opener.open(urllib.request.Request(base + "/logincheck", data=data), timeout=15).read().decode("utf-8", "replace")
    except Exception:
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
        return text[:140].replace("\n", " ")
    keep = {k: doc.get(k) for k in ("status", "http_status", "error", "cli_error") if k in doc}
    return json.dumps(keep)[:260]

boxes = [
    ("fg2", "https://127.0.0.1:8445", os.environ["FG2_USER"], os.environ["FG2_PASS"]),
    ("fg1", "https://127.0.0.1:8443", os.environ["FG1_USER"], os.environ["FG1_PASS"]),
]
for name, base, user, password in boxes:
    opener, token, flag = login(base, user, password)
    print("%s login %s" % (name, flag))
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/vdom?action=schema")
    doc = json.loads(text)
    results = doc.get("results") or {}
    size = results.get("max_table_size", results.get("max-table-size", "unknown"))
    print("%s schema-max %s keys %s" % (name, size, ",".join(list(results)[:12])))
    if size not in (1, "1"):
        print("%s skip-reboot" % name)
        continue
    try:
        code, text = call(opener, token, "POST", base + "/api/v2/monitor/system/os/reboot", {"event_log_message": "apply multi-vdom"})
        print("%s reboot %s %s" % (name, code, brief(text)))
    except Exception as exc:
        print("%s reboot disconnected %s" % (name, type(exc).__name__))

print("waiting")
deadline = time.time() + 420
ready = {name: False for name, *_ in boxes}
while time.time() < deadline and not all(ready.values()):
    time.sleep(20)
    for name, base, user, password in boxes:
        if ready[name]:
            continue
        opener, token, flag = login(base, user, password)
        if not token:
            print("%s still %s" % (name, flag))
            continue
        code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/global")
        mode = (json.loads(text).get("results") or {}).get("vdom-mode")
        code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/vdom?action=schema")
        size = (json.loads(text).get("results") or {}).get("max_table_size", "unknown")
        print("%s up mode %s schema-max %s" % (name, mode, size))
        ready[name] = True

for name, base, user, password in boxes:
    opener, token, flag = login(base, user, password)
    if not token:
        print("%s final %s" % (name, flag))
        continue
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/vdom?scope=global")
    have = [row.get("name") for row in (json.loads(text).get("results") or [])]
    print("%s vdoms %s" % (name, ",".join(have)))
    if "service" not in have:
        code, text = call(opener, token, "POST", base + "/api/v2/cmdb/system/vdom?scope=global", {"name": "service"})
        print("%s create %s %s" % (name, code, brief(text)))
        code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/vdom?scope=global")
        have = [row.get("name") for row in (json.loads(text).get("results") or [])]
        print("%s vdoms %s" % (name, ",".join(have)))
    code, text = call(opener, token, "GET", base + "/api/v2/cmdb/system/interface?vdom=root")
    for row in json.loads(text).get("results") or []:
        if row.get("name") in ("port2", "port3"):
            print("%s %s vdom=%s ip=%s status=%s" % (name, row.get("name"), row.get("vdom"), row.get("ip"), row.get("status")))
PY
REMOTE

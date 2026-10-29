#!/bin/bash
# Read-only FortiGate VDOM and config inventory. Does not print credentials.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT

read -r FG_USER FG_PASS < <(ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
user=$(kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get secret fortigate-admin -o go-template='{{index .data "username"}}' | base64 -d)
pass=$(kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get secret fortigate-admin -o go-template='{{index .data "password"}}' | base64 -d)
printf '%s %s\n' "$user" "$pass"
REMOTE
)

ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 "FG_USER=$(printf %q "$FG_USER") FG_PASS=$(printf %q "$FG_PASS") bash -s" << 'REMOTE'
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
    try:
        raw = opener.open(req, timeout=20).read().decode("utf-8", "replace")
    except Exception as exc:
        return None, "", type(exc).__name__
    token = ""
    for c in jar:
        if c.name.startswith("ccsrftoken"):
            token = c.value.strip('"')
    return opener, token, raw[:1]

def call(opener, token, path):
    req = urllib.request.Request(path, method="GET")
    req.add_header("X-CSRFTOKEN", token)
    try:
        resp = opener.open(req, timeout=30)
        text = resp.read().decode("utf-8", "replace")
        code = resp.status
    except urllib.error.HTTPError as exc:
        text = exc.read().decode("utf-8", "replace")
        code = exc.code
    try:
        doc = json.loads(text)
    except json.JSONDecodeError:
        doc = {}
    return code, doc

def limits(doc):
    results = doc.get("results") or {}
    if not isinstance(results, dict):
        return {}
    keep = {}
    for key in ("max_table_size", "max_table_size_vdom", "max_table_size_global", "max_table_size_item"):
        if key in results:
            keep[key] = results[key]
    return keep

user = os.environ["FG_USER"]
password = os.environ["FG_PASS"]
boxes = [("fg1", "https://127.0.0.1:8443"), ("fg2", "https://127.0.0.1:8445")]
for name, base in boxes:
    opener, token, flag = login(base, user, password)
    print("== %s login %s ==" % (name, flag))
    if not token:
        continue
    code, doc = call(opener, token, base + "/api/v2/cmdb/system/global")
    g = doc.get("results") or {}
    print("vdom-mode", g.get("vdom-mode"), "hostname", g.get("hostname"), "admin", g.get("admin-sport"))
    code, doc = call(opener, token, base + "/api/v2/cmdb/system/vdom?scope=global")
    rows = doc.get("results") or []
    print("vdoms", [r.get("name") for r in rows], "http", code)
    code, doc = call(opener, token, base + "/api/v2/cmdb/system/vdom?action=schema&scope=global")
    print("vdom-schema", json.dumps(limits(doc)))
    code, doc = call(opener, token, base + "/api/v2/cmdb/system/interface?action=schema&scope=global")
    print("interface-schema", json.dumps(limits(doc)))
    code, doc = call(opener, token, base + "/api/v2/monitor/license/status")
    lic = doc.get("results") or {}
    vdom = lic.get("vdom") if isinstance(lic, dict) else None
    print("license-vdom", json.dumps(vdom)[:300] if vdom is not None else "absent")
    code, doc = call(opener, token, base + "/api/v2/cmdb/system/interface?scope=global")
    for row in doc.get("results") or []:
        if row.get("type") in ("physical", "vlan") or str(row.get("name", "")).startswith("port"):
            print("if", row.get("name"), "type", row.get("type"), "vdom", row.get("vdom"), "ip", row.get("ip"), "status", row.get("status"), "role", row.get("role"))
    code, doc = call(opener, token, base + "/api/v2/cmdb/router/bgp?vdom=root")
    bgp = doc.get("results") or {}
    neighbors = bgp.get("neighbor") or []
    print("bgp as", bgp.get("as"), "router-id", bgp.get("router-id"), "neighbors", len(neighbors) if isinstance(neighbors, list) else type(neighbors).__name__)
    if isinstance(neighbors, list):
        for n in neighbors:
            print("  neighbor", n.get("ip"), "remote-as", n.get("remote-as"), "interface", n.get("interface"), "evpn", n.get("activate-evpn"))
    code, doc = call(opener, token, base + "/api/v2/cmdb/firewall/policy?vdom=root")
    policies = doc.get("results") or []
    print("policies", len(policies) if isinstance(policies, list) else code)
    if isinstance(policies, list):
        for p in policies:
            print("  policy", p.get("policyid"), p.get("name"), p.get("srcintf"), p.get("dstintf"), p.get("action"))
PY
REMOTE

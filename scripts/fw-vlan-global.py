#!/usr/bin/env python3
"""Switch the FortiGate session to global and create the VLAN interfaces."""

import json
import os
import ssl
import urllib.error
import urllib.parse
import urllib.request
import http.cookiejar

ctx = ssl._create_unverified_context()
BASE = "https://100.124.186.50:8443"


def login(user, password):
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(
        urllib.request.HTTPSHandler(context=ctx),
        urllib.request.HTTPCookieProcessor(jar),
    )
    data = urllib.parse.urlencode(
        {"username": user, "secretkey": password, "ajax": "1"}
    ).encode()
    raw = opener.open(urllib.request.Request(BASE + "/logincheck", data=data), timeout=25).read().decode("utf-8", "replace")
    token = ""
    for cookie in jar:
        if cookie.name.startswith("ccsrftoken"):
            token = cookie.value.strip('"')
    return opener, token, raw[:1]


def call(opener, token, method, path, body=None, headers=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method)
    req.add_header("X-CSRFTOKEN", token)
    if body is not None:
        req.add_header("Content-Type", "application/json")
    for key, value in (headers or {}).items():
        req.add_header(key, value)
    try:
        resp = opener.open(req, timeout=40)
        text = resp.read().decode("utf-8", "replace")
        code = resp.status
    except urllib.error.HTTPError as exc:
        text = exc.read().decode("utf-8", "replace")
        code = exc.code
    try:
        doc = json.loads(text)
    except json.JSONDecodeError:
        doc = {}
    print("%s %s %s" % (method, path.split("?")[0], code))
    for line in doc.get("cli_error") or []:
        print("  %s" % " ".join(str(line).split())[:240])
    return code, doc


def main():
    opener, token, flag = login(os.environ["FG_USER"], os.environ["FG_PASS"])
    print("login %s" % flag)
    code, doc = call(opener, token, "GET", "/api/v2/monitor/license/status")
    vm = (doc.get("results") or {}).get("vm") or {}
    if isinstance(vm, dict):
        print("vm %s" % json.dumps({key: vm.get(key) for key in ("type", "status", "valid", "license_model") if key in vm})[:300])
        print("vm keys %s" % ",".join(sorted(vm)[:30]))

    code, doc = call(opener, token, "GET", "/api/v2/monitor/web-ui/state")
    results = doc.get("results") or {}
    if isinstance(results, dict):
        keep = {}
        for key in ("admin_using_default_password", "vdom", "vdom_mode", "global_admin", "admin_type", "features"):
            if key in results:
                keep[key] = results[key]
        print("state %s" % json.dumps(keep)[:400])

    for path, body in (
        ("/api/v2/monitor/web-ui/select-vdom", {"vdom": "global"}),
        ("/api/v2/monitor/web-ui/vdom", {"vdom": "global"}),
    ):
        call(opener, token, "POST", path, body)

    vlan = {
        "name": "vlan21",
        "vdom": "root",
        "type": "vlan",
        "vlanid": 21,
        "interface": "port2",
        "ip": "10.21.0.1 255.255.255.0",
        "allowaccess": "ping",
        "status": "up",
    }
    call(opener, token, "POST", "/api/v2/cmdb/system/interface?scope=global", vlan, {"X-VDOM": "global"})
    code, doc = call(opener, token, "GET", "/api/v2/cmdb/system/interface?scope=global")
    names = [row.get("name") for row in (doc.get("results") or []) if isinstance(row, dict)]
    print("names %s" % ",".join(names))


if __name__ == "__main__":
    main()

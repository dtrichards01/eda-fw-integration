#!/usr/bin/env python3
"""Try to set the VLAN on the existing FortiGate ports. Restore the address either way."""

import json
import os
import ssl
import urllib.parse
import urllib.request
import http.cookiejar
import urllib.error

ctx = ssl._create_unverified_context()
BASE = "https://100.124.186.50:8443"


def login(user, password):
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(
        urllib.request.HTTPSHandler(context=ctx),
        urllib.request.HTTPCookieProcessor(jar),
    )
    data = urllib.parse.urlencode({"username": user, "secretkey": password, "ajax": "1"}).encode()
    raw = opener.open(urllib.request.Request(BASE + "/logincheck", data=data), timeout=25).read().decode("utf-8", "replace")
    token = ""
    for cookie in jar:
        if cookie.name.startswith("ccsrftoken"):
            token = cookie.value.strip('"')
    return opener, token, raw[:1]


def call(opener, token, method, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method)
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
    try:
        doc = json.loads(text)
    except json.JSONDecodeError:
        doc = {}
    errors = doc.get("cli_error") or []
    print("%s %s %s %s" % (method, path.split("?")[0], code, " ".join(str(line) for line in errors)[:180]))
    return code, doc


def main():
    opener, token, flag = login(os.environ["FG_USER"], os.environ["FG_PASS"])
    print("login %s" % flag)
    call(
        opener,
        token,
        "PUT",
        "/api/v2/cmdb/system/interface/port2",
        {"name": "port2", "ip": "10.21.0.1 255.255.255.0", "allowaccess": "ping", "status": "up", "vlanid": 21},
    )
    call(
        opener,
        token,
        "PUT",
        "/api/v2/cmdb/system/interface/port3",
        {"name": "port3", "ip": "10.22.0.1 255.255.255.0", "allowaccess": "ping", "status": "up", "vlanid": 22},
    )
    code, doc = call(opener, token, "GET", "/api/v2/cmdb/system/interface")
    for row in doc.get("results") or []:
        if row.get("name") in ("port2", "port3"):
            print("%s ip %s vlan %s type %s" % (row.get("name"), row.get("ip"), row.get("vlanid"), row.get("type")))
    code, doc = call(opener, token, "GET", "/api/v2/cmdb/router/bgp?vdom=root")
    results = doc.get("results") or {}
    if isinstance(results, list):
        results = results[0] if results else {}
    print("bgp as %s" % results.get("as"))
    for row in results.get("neighbor") or []:
        if isinstance(row, dict):
            print("neighbor %s remote %s if %s" % (row.get("ip"), row.get("remote-as"), row.get("interface")))


if __name__ == "__main__":
    main()

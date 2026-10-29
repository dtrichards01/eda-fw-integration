#!/usr/bin/env python3
"""Retry FortiGate 1 VLAN interfaces. Print errors only, never credentials."""

import json
import os
import ssl
import urllib.error
import urllib.parse
import urllib.request
import http.cookiejar

ctx = ssl._create_unverified_context()


def login(base, user, password):
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(
        urllib.request.HTTPSHandler(context=ctx),
        urllib.request.HTTPCookieProcessor(jar),
    )
    data = urllib.parse.urlencode(
        {"username": user, "secretkey": password, "ajax": "1"}
    ).encode()
    req = urllib.request.Request(base + "/logincheck", data=data)
    raw = opener.open(req, timeout=25).read().decode("utf-8", "replace")
    token = ""
    for cookie in jar:
        if cookie.name.startswith("ccsrftoken"):
            token = cookie.value.strip('"')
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


def load(text):
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return {}


def main():
    user = os.environ["FG_USER"]
    password = os.environ["FG_PASS"]
    opener, token, flag = login("https://100.124.186.50:8443", user, password)
    print("fg1 login %s" % flag)
    if flag != "1" or not token:
        return

    def req(method, path, body=None):
        code, text = call(opener, token, method, "https://100.124.186.50:8443" + path, body)
        doc = load(text)
        errors = doc.get("cli_error") or []
        print("%s %s %s" % (method, path.split("?")[0], code))
        for line in errors:
            print("  %s" % " ".join(str(line).split())[:300])
        return code, doc

    code, doc = req("GET", "/api/v2/cmdb/router/bgp?vdom=root")
    results = doc.get("results") or {}
    if isinstance(results, list):
        results = results[0] if results else {}
    print("bgp as %s router-id %s" % (results.get("as"), results.get("router-id")))
    neighbors = results.get("neighbor") or []
    if isinstance(neighbors, dict):
        neighbors = [neighbors]
    for row in neighbors:
        if isinstance(row, dict):
            print(
                "neighbor ip %s remote-as %s interface %s keys %s"
                % (row.get("ip"), row.get("remote-as"), row.get("interface"), ",".join(sorted(row)[:12]))
            )

    attempts = [
        {"name": "vlan21", "vdom": "root", "type": "vlan", "vlanid": 21, "interface": "port2", "ip": "10.21.0.1 255.255.255.0", "allowaccess": "ping", "status": "up"},
        {"name": "v21", "type": "vlan", "vlanid": 21, "interface": "port2"},
    ]
    for body in attempts:
        req("POST", "/api/v2/cmdb/system/interface", body)
        req("POST", "/api/v2/cmdb/system/interface?vdom=root", body)

    code, doc = req("GET", "/api/v2/monitor/license/status")
    lic = doc.get("results") or {}
    if isinstance(lic, dict):
        for key in ("vdom", "interface", "forticare"):
            if key in lic:
                print("license %s %s" % (key, json.dumps(lic[key])[:180]))


if __name__ == "__main__":
    main()

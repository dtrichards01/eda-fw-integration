#!/usr/bin/env python3
"""Find why FortiGate refuses a new VLAN interface. No secrets."""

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
    raw = opener.open(req if False else urllib.request.Request(base + "/logincheck", data=data), timeout=25).read().decode("utf-8", "replace")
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
    base = "https://100.124.186.50:8443"
    opener, token, flag = login(base, user, password)
    print("login %s" % flag)

    def req(method, path, body=None):
        code, text = call(opener, token, method, base + path, body)
        return code, load(text), text

    code, doc, _ = req("GET", "/api/v2/cmdb/system/interface?action=schema")
    results = doc.get("results") or {}
    interesting = {}
    if isinstance(results, dict):
        for key in ("max_table_size", "max_table_size_vdom", "max_table_size_global", "max_table_size_item", "mkey_type", "path", "name"):
            if key in results:
                interesting[key] = results[key]
        print("schema keys %s" % ",".join(sorted(results)[:40]))
    print("schema limits %s" % json.dumps(interesting)[:400])

    code, doc, _ = req("GET", "/api/v2/cmdb/system/interface")
    rows = doc.get("results") or []
    print("interface count %s" % len(rows))
    for row in rows:
        if row.get("name") in ("port2", "port3", "fortilink"):
            print(
                "%s role %s status %s type %s vdom %s members %s"
                % (
                    row.get("name"),
                    row.get("role"),
                    row.get("status"),
                    row.get("type"),
                    row.get("vdom"),
                    row.get("member") or row.get("members"),
                )
            )

    code, doc, _ = req("GET", "/api/v2/monitor/license/status")
    lic = doc.get("results") or {}
    if isinstance(lic, dict):
        print("license keys %s" % ",".join(sorted(lic)))

    body = {
        "name": "vlan21",
        "vdom": "root",
        "type": "vlan",
        "vlanid": 21,
        "interface": "port2",
    }
    code, doc, _ = req("POST", "/api/v2/cmdb/system/interface", body)
    print("minimal vlan21 %s" % code)
    for line in doc.get("cli_error") or []:
        print("  %s" % " ".join(str(line).split())[:300])


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Create FortiGate 1 VLANs in the global table. The per-VDOM table size is 0."""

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
    print("%s %s %s" % (method, path.split("?")[0], code))
    for line in doc.get("cli_error") or []:
        print("  %s" % " ".join(str(line).split())[:300])
    return code, doc


def clean(value):
    if isinstance(value, dict):
        return {key: clean(item) for key, item in value.items() if not str(key).startswith("q_")}
    if isinstance(value, list):
        return [clean(item) for item in value]
    return value


def rows(doc):
    results = doc.get("results")
    if isinstance(results, list):
        return results
    if isinstance(results, dict):
        return [results]
    return []


def replace_name(value, mapping):
    changed = False
    if isinstance(value, list):
        for item in value:
            if isinstance(item, dict):
                for key in ("name", "interface-name"):
                    if item.get(key) in mapping:
                        item[key] = mapping[item[key]]
                        changed = True
    return changed


def main():
    opener, token, flag = login(os.environ["FG_USER"], os.environ["FG_PASS"])
    print("login %s" % flag)
    if flag != "1" or not token:
        return
    vlans = [
        ("vlan21", 21, "port2", "10.21.0.1 255.255.255.0"),
        ("vlan22", 22, "port3", "10.22.0.1 255.255.255.0"),
    ]
    for name, vlanid, parent, ip in vlans:
        body = {
            "name": name,
            "vdom": "root",
            "type": "vlan",
            "vlanid": vlanid,
            "interface": parent,
            "ip": ip,
            "allowaccess": "ping",
            "status": "up",
        }
        code, _ = call(opener, token, "POST", "/api/v2/cmdb/system/interface?scope=global", body)
        if code >= 300:
            call(opener, token, "PUT", "/api/v2/cmdb/system/interface/" + name + "?scope=global", body)

    mapping = {"port2": "vlan21", "port3": "vlan22"}
    code, doc = call(opener, token, "GET", "/api/v2/cmdb/firewall/policy?vdom=root")
    if code < 300:
        for row in rows(doc):
            cloned = clean(row)
            changed = replace_name(cloned.get("srcintf"), mapping)
            changed = replace_name(cloned.get("dstintf"), mapping) or changed
            if not changed:
                continue
            ident = cloned.get("policyid")
            call(opener, token, "PUT", "/api/v2/cmdb/firewall/policy/%s?vdom=root" % ident, cloned)

    code, doc = call(opener, token, "GET", "/api/v2/cmdb/router/bgp?vdom=root")
    results = doc.get("results") or {}
    if isinstance(results, list):
        results = results[0] if results else {}
    bgp = clean(results)
    neighbors = bgp.get("neighbor") or []
    if isinstance(neighbors, dict):
        neighbors = [neighbors]
    changed = False
    for row in neighbors:
        if not isinstance(row, dict):
            continue
        if row.get("ip") == "10.21.0.254" and row.get("interface") != "vlan21":
            row["interface"] = "vlan21"
            changed = True
        if row.get("ip") == "10.22.0.254" and row.get("interface") != "vlan22":
            row["interface"] = "vlan22"
            changed = True
    if changed:
        bgp["neighbor"] = neighbors
        bgp["as"] = 65201
        call(opener, token, "PUT", "/api/v2/cmdb/router/bgp?vdom=root", bgp)

    code, doc = call(opener, token, "GET", "/api/v2/cmdb/system/interface?scope=global")
    for row in rows(doc):
        if row.get("name") in ("vlan21", "vlan22", "port2", "port3"):
            print("%s type %s vlan %s parent %s ip %s" % (row.get("name"), row.get("type"), row.get("vlanid"), row.get("interface"), row.get("ip")))


if __name__ == "__main__":
    main()

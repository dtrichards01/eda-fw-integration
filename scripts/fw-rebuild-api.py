#!/usr/bin/env python3
"""Cut FortiGate 1 onto VLAN PE/CE and address FortiGate 2. Prints no secrets."""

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


def short(text):
    flat = " ".join(text.split())
    return flat[:220]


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


def names(value):
    out = []
    if isinstance(value, list):
        for item in value:
            if isinstance(item, dict):
                out.append(item.get("name") or item.get("interface-name") or "")
            else:
                out.append(str(item))
    return [item for item in out if item]


def replace_name(value, mapping):
    changed = False
    if isinstance(value, list):
        for item in value:
            if isinstance(item, dict):
                for key in ("name", "interface-name"):
                    current = item.get(key)
                    if current in mapping:
                        item[key] = mapping[current]
                        changed = True
    return changed


class Box:
    def __init__(self, label, base, user, password):
        self.label = label
        self.base = base
        self.opener, self.token, flag = login(base, user, password)
        self.ok = flag == "1" and bool(self.token)
        print("%s login %s" % (label, flag))

    def req(self, method, path, body=None):
        code, text = call(self.opener, self.token, method, self.base + path, body)
        if code >= 300:
            print("%s %s %s %s" % (self.label, method, path.split("?")[0], code))
            print("%s %s" % (self.label, short(text)))
        return code, load(text)

    def interfaces(self):
        code, doc = self.req("GET", "/api/v2/cmdb/system/interface")
        found = {}
        if code < 300:
            for row in rows(doc):
                name = row.get("name") or ""
                if name:
                    found[name] = row
                    print(
                        "%s if %s type %s vlan %s parent %s ip %s vdom %s"
                        % (
                            self.label,
                            name,
                            row.get("type"),
                            row.get("vlanid"),
                            row.get("interface"),
                            row.get("ip"),
                            row.get("vdom"),
                        )
                    )
        return found

    def put_ip(self, name, ip, allowaccess):
        code, _ = self.req(
            "PUT",
            "/api/v2/cmdb/system/interface/" + urllib.parse.quote(name),
            {"name": name, "ip": ip, "allowaccess": allowaccess, "status": "up"},
        )
        print("%s put %s %s" % (self.label, name, code))
        return code < 300

    def ensure_vlan(self, name, vlanid, parent, ip):
        body = {
            "name": name,
            "vdom": "root",
            "type": "vlan",
            "vlanid": vlanid,
            "interface": parent,
            "ip": ip,
            "allowaccess": "ping",
            "status": "up",
            "mode": "static",
            "role": "lan",
        }
        code, _ = self.req("POST", "/api/v2/cmdb/system/interface", body)
        if code >= 300:
            code, _ = self.req(
                "PUT",
                "/api/v2/cmdb/system/interface/" + urllib.parse.quote(name),
                body,
            )
        print("%s vlan %s %s" % (self.label, name, code))
        return code < 300

    def retarget(self, path, mapping):
        code, doc = self.req("GET", path)
        if code >= 300:
            return
        for row in rows(doc):
            ident = row.get("policyid") or row.get("name")
            if ident is None:
                continue
            cloned = clean(row)
            changed = False
            for key in ("srcintf", "dstintf", "interface"):
                if replace_name(cloned.get(key), mapping):
                    changed = True
            if not changed:
                continue
            target = path.split("?")[0] + "/" + urllib.parse.quote(str(ident))
            if "?" in path:
                target += "?" + path.split("?", 1)[1]
            put_code, _ = self.req("PUT", target, cloned)
            print("%s retarget %s %s" % (self.label, ident, put_code))

    def set_bgp(self, local_as, neighbors):
        code, doc = self.req("GET", "/api/v2/cmdb/router/bgp?vdom=root")
        if code >= 300:
            return
        current = {}
        results = doc.get("results")
        if isinstance(results, dict):
            current = clean(results)
        elif isinstance(results, list) and results and isinstance(results[0], dict):
            current = clean(results[0])
        current["as"] = local_as
        if not current.get("router-id"):
            current["router-id"] = neighbors[0][2]
        existing = current.get("neighbor")
        if not isinstance(existing, list):
            existing = []
        by_ip = {}
        for row in existing:
            if isinstance(row, dict) and row.get("ip"):
                by_ip[row["ip"]] = row
        for ip, remote_as, interface in neighbors:
            row = by_ip.get(ip, {"ip": ip})
            row["ip"] = ip
            row["remote-as"] = remote_as
            row["interface"] = interface
            by_ip[ip] = row
        current["neighbor"] = list(by_ip.values())
        put_code, _ = self.req("PUT", "/api/v2/cmdb/router/bgp?vdom=root", current)
        print("%s bgp as %s %s" % (self.label, local_as, put_code))

    def ensure_policy(self, name, src, dst):
        code, doc = self.req("GET", "/api/v2/cmdb/firewall/policy?vdom=root")
        if code >= 300:
            return
        for row in rows(doc):
            srcs = names(row.get("srcintf"))
            dsts = names(row.get("dstintf"))
            if src in srcs and dst in dsts:
                print("%s policy exists %s" % (self.label, row.get("policyid")))
                return
        body = {
            "name": name,
            "srcintf": [{"name": src}],
            "dstintf": [{"name": dst}],
            "srcaddr": [{"name": "all"}],
            "dstaddr": [{"name": "all"}],
            "action": "accept",
            "schedule": "always",
            "service": [{"name": "ALL"}],
            "nat": "disable",
            "status": "enable",
        }
        put_code, _ = self.req("POST", "/api/v2/cmdb/firewall/policy?vdom=root", body)
        print("%s policy %s %s" % (self.label, name, put_code))


def main():
    user = os.environ["FG_USER"]
    password = os.environ["FG_PASS"]
    fg1 = Box("fg1", "https://100.124.186.50:8443", user, password)
    fg2 = Box("fg2", "https://100.124.186.50:8445", user, password)
    if fg1.ok:
        fg1.interfaces()
        fg1.put_ip("port2", "0.0.0.0 0.0.0.0", "")
        fg1.put_ip("port3", "0.0.0.0 0.0.0.0", "")
        fg1.ensure_vlan("vlan21", 21, "port2", "10.21.0.1 255.255.255.0")
        fg1.ensure_vlan("vlan22", 22, "port3", "10.22.0.1 255.255.255.0")
        mapping = {"port2": "vlan21", "port3": "vlan22"}
        fg1.retarget("/api/v2/cmdb/firewall/policy?vdom=root", mapping)
        fg1.retarget("/api/v2/cmdb/system/zone?vdom=root", mapping)
        fg1.set_bgp(
            65201,
            [
                ("10.21.0.254", 65001, "vlan21"),
                ("10.22.0.254", 65001, "vlan22"),
            ],
        )
        fg1.interfaces()
    if fg2.ok:
        fg2.interfaces()
        fg2.put_ip("port2", "10.23.0.1 255.255.255.0", "ping")
        fg2.put_ip("port3", "10.24.0.1 255.255.255.0", "ping")
        fg2.ensure_policy("local-remote", "port2", "port3")
        fg2.ensure_policy("remote-local", "port3", "port2")
        fg2.set_bgp(
            65001,
            [
                ("10.23.0.254", 65001, "port2"),
                ("10.24.0.254", 65001, "port3"),
            ],
        )
        fg2.interfaces()


if __name__ == "__main__":
    main()

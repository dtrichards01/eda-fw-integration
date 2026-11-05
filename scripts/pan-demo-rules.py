#!/usr/bin/env python3
"""Add the hybrid WATCH demo's exported policy to the Palo Alto, and nothing else.

Run on k0r4:  python3 ~/fw-demo/pan-demo-rules.py [show|check|add|stage|remove|revert]

  show    print what would be created; does not contact the PAN
  check   log in and list which of these objects already exist; no changes
  add     create them and commit (default)
  stage   create them without a commit, to review and commit in the PAN UI
  remove  delete exactly these objects and commit
  revert  discard ALL uncommitted PAN changes (for example a run that was cut off)

Don't run two copies at once: they log in as the same user and share one
candidate config.

Talks to the PAN through the XML API only, with the credentials of the
palo-alto Firewall's Secret (read with kubectl). Never prints a secret.
Does not touch EDA, the demo hosts, the watch rule or any other PAN object.
Once committed, EDA translates the first four rules within about 30 seconds
into policy fw-palo-alto and GroupTags eda-red, eda-blue and eda-green. The
fifth, EDA-BLUE-to-RED1-SSH, is the bad rule: its destination group holds a
/32, so EDA rejects it (UNSUPPORTED, IDENTITY_UNRESOLVED; the group shows
HOST_MEMBER_NOT_SUPPORTED), builds nothing for it, and the firewall alone
enforces it.

To remove them by hand in the PAN UI instead of `remove`, see "Cleaning up by
hand in the PAN UI" in firewall/docs/DEMO-HYBRID-WATCH.md.
"""
import base64
import json
import re
import ssl
import subprocess
import sys
import time
import urllib.parse
import urllib.request

NS = "clab-srl-leaf-spine-dcgw"
K = ["kubectl", "--context", "admin@eda-compute-cluster"]
V = "/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys1']"
RULES = V + "/rulebase/security/rules"
ANCHOR = "lab-untagged"
EXPORT_TAG = "eda-export-to-gbp"

ADDRESSES = (("eda-red-subnet", "10.31.1.0/24", "RED IRB subnet, VLAN fw-pan-inside"),
             ("eda-blue-subnet", "10.31.3.0/24", "BLUE IRB subnet, VLAN fw-pan-blue"),
             ("eda-green-subnet", "10.31.4.0/24", "GREEN IRB subnet, VLAN fw-pan-green"),
             ("eda-red-1-ip", "10.31.1.10/32", "host fw-demo-red-1"))
GROUPS = (("eda-red", "eda-red-subnet"), ("eda-blue", "eda-blue-subnet"), ("eda-green", "eda-green-subnet"),
          ("eda-red-1", "eda-red-1-ip"))
SERVICES = (("eda-tcp-web", "80,443"), ("eda-tcp-ssh", "22"))
# The last rule is the bad one: a GroupTag is a whole fabric subnet, so EDA
# refuses a group holding a /32 (HOST_MEMBER_NOT_SUPPORTED) and translates the
# rest. It stays last and overlaps no other rule: a refused rule makes every
# later rule it overlaps PRECEDENCE_AMBIGUOUS.
RULE_SET = (("EDA-RED-to-BLUE-WEB", "eda-red", "eda-blue", "eda-tcp-web", "allow", "RED may reach BLUE on the web ports"),
            ("EDA-RED-to-BLUE-SSH", "eda-red", "eda-blue", "eda-tcp-ssh", "deny", "RED may not SSH to BLUE"),
            ("EDA-BLUE-to-GREEN-WEB", "eda-blue", "eda-green", "eda-tcp-web", "allow", "BLUE may reach GREEN on the web ports"),
            ("EDA-RED-to-GREEN-DENY", "eda-red", "eda-green", "any", "deny", "RED may not reach GREEN at all"),
            ("EDA-BLUE-to-RED1-SSH", "eda-blue", "eda-red-1", "eda-tcp-ssh", "allow",
             "BLUE may SSH to host red-1. EDA rejects it: a /32 cannot be a GroupTag"))

ctx = ssl._create_unverified_context()
# The PAN is on the lab network; never send its API calls to an http(s)_proxy from the login shell.
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=ctx))


def members(tag, values):
    return "<%s>%s</%s>" % (tag, "".join("<member>%s</member>" % v for v in values), tag)


def rule_xml(src, dst, service, action, description):
    return (members("from", ["inside"]) + members("to", ["inside"]) + members("source", [src])
            + members("destination", [dst]) + members("source-user", ["any"]) + members("category", ["any"])
            + members("application", ["any"]) + members("service", [service])
            + "<action>%s</action><log-end>yes</log-end>" % action + members("tag", [EXPORT_TAG])
            + "<description>%s</description>" % description)


def objects():
    """(kind, name, xpath, element) in creation order."""
    out = [("tag", EXPORT_TAG, V + "/tag/entry[@name='%s']" % EXPORT_TAG,
            "<color>color3</color><comments>EDA exports this rule to the fabric microsegmentation policy</comments>")]
    for name, prefix, desc in ADDRESSES:
        out.append(("address", name, V + "/address/entry[@name='%s']" % name,
                    "<ip-netmask>%s</ip-netmask><description>%s</description>" % (prefix, desc)))
    for name, member in GROUPS:
        out.append(("address-group", name, V + "/address-group/entry[@name='%s']" % name, members("static", [member])))
    for name, ports in SERVICES:
        out.append(("service", name, V + "/service/entry[@name='%s']" % name,
                    "<protocol><tcp><port>%s</port></tcp></protocol>" % ports))
    for name, src, dst, svc, action, desc in RULE_SET:
        out.append(("rule", name, RULES + "/entry[@name='%s']" % name, rule_xml(src, dst, svc, action, desc)))
    return out


def kjson(*args):
    r = subprocess.run(K + list(args) + ["-o", "json"], capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit("kubectl %s: %s" % (" ".join(args), r.stderr.strip()))
    return json.loads(r.stdout)


class PAN:
    def __init__(self):
        fw = kjson("-n", NS, "get", "firewall.firewall.eda.labs", "palo-alto")
        self.url = fw["spec"]["management"]["url"].rstrip("/") + "/api/"
        self.secret = fw["spec"]["management"]["secretRef"]
        self.login()

    def login(self):
        sec = kjson("-n", NS, "get", "secret", self.secret)["data"]
        body = self.post({"type": "keygen", "user": base64.b64decode(sec["username"]).decode(),
                          "password": base64.b64decode(sec["password"]).decode()})
        m = re.search(r"<key>([^<]+)</key>", body)
        if not m:
            raise SystemExit("PAN login failed")
        self.key = m.group(1)

    def post(self, params):
        data = urllib.parse.urlencode(params).encode()
        with opener.open(self.url, data=data, timeout=120) as r:
            return r.read().decode("utf-8", "replace")

    def call(self, params):
        body = self.post(dict(params, key=self.key))
        if 'status="unauth"' in body or "Session timed out" in body:
            # The API key is replaced when another client logs in as the same user.
            self.login()
            body = self.post(dict(params, key=self.key))
        return body

    def config(self, action, xpath, **extra):
        body = self.call(dict({"type": "config", "action": action, "xpath": xpath}, **extra))
        return 'status="success"' in body, body

    def exists(self, xpath):
        ok, body = self.config("get", xpath)
        return ok and "<entry " in body

    def pending(self):
        body = self.call({"type": "op", "cmd": "<check><pending-changes></pending-changes></check>"})
        return "<result>yes</result>" in body

    def commit(self, description):
        for _ in range(8):
            body = self.call({"type": "commit", "cmd": "<commit><description>%s</description></commit>" % description})
            m = re.search(r"<job>(\d+)</job>", body)
            if m:
                break
            if "no changes" in body.lower():
                print("commit: no changes")
                return True
            print("commit busy, retrying in 15 s")
            time.sleep(15)
        else:
            raise SystemExit("commit never started")
        job = m.group(1)
        print("commit job %s" % job, end="", flush=True)
        for _ in range(80):
            body = self.call({"type": "op", "cmd": "<show><jobs><id>%s</id></jobs></show>" % job})
            if "<status>FIN</status>" in body:
                result = re.search(r"<result>([A-Z]+)</result>", body)
                print(" %s" % (result.group(1) if result else "?"))
                if not result or result.group(1) != "OK":
                    print(" ".join(re.findall(r"<line>([^<]*)</line>", body))[:600])
                    return False
                return True
            print(".", end="", flush=True)
            time.sleep(5)
        print(" still running; check Tasks in the PAN UI")
        return False


def show():
    print("Creates on the Palo Alto, vsys1:")
    print("  tag            %s" % EXPORT_TAG)
    for name, prefix, desc in ADDRESSES:
        print("  address        %-18s %-14s %s" % (name, prefix, desc))
    for name, member in GROUPS:
        print("  address-group  %-18s static, member %s" % (name, member))
    for name, ports in SERVICES:
        print("  service        %-18s tcp %s" % (name, ports))
    print("  rules, zone inside to inside, application any, log at session end, tag %s," % EXPORT_TAG)
    print("  placed above %s:" % ANCHOR)
    for name, src, dst, svc, action, _ in RULE_SET:
        print("    %-23s %-9s -> %-9s %-12s %s" % (name, src, dst, svc, action))


def check(pan):
    for kind, name, xpath, _ in objects():
        print("  %-14s %-23s %s" % (kind, name, "exists" if pan.exists(xpath) else "absent"))
    print("  candidate config has uncommitted changes: %s" % ("yes" if pan.pending() else "no"))


PENDING = ("The PAN candidate config already has uncommitted changes, and a commit would include them.\n"
           "Commit them in the PAN UI, or discard them with: python3 %s revert" % sys.argv[0])


def revert(pan):
    if not pan.pending():
        print("No uncommitted changes; nothing to revert.")
        return
    body = pan.call({"type": "op", "cmd": "<revert><config></config></revert>"})
    if 'status="success"' not in body:
        raise SystemExit("revert failed: %s" % body[:300])
    print("Uncommitted changes discarded; the candidate config is the running config again: %s"
          % ("no" if not pan.pending() else "still pending, check the PAN UI"))


def add(pan, commit):
    if pan.pending():
        raise SystemExit(PENDING)
    for kind, name, xpath, element in objects():
        ok, body = pan.config("set", xpath, element=element)
        if not ok:
            raise SystemExit("set %s %s failed: %s" % (kind, name, body[:300]))
        print("  set %-14s %s" % (kind, name))
    if pan.exists(RULES + "/entry[@name='%s']" % ANCHOR):
        for name, *_ in RULE_SET:
            ok, body = pan.config("move", RULES + "/entry[@name='%s']" % name, where="before", dst=ANCHOR)
            if not ok:
                raise SystemExit("move %s failed: %s" % (name, body[:300]))
        print("  moved the %d rules above %s" % (len(RULE_SET), ANCHOR))
    else:
        for name, *_ in reversed(RULE_SET):
            pan.config("move", RULES + "/entry[@name='%s']" % name, where="top")
        print("  %s not found; moved the %d rules to the top" % (ANCHOR, len(RULE_SET)))
    if commit:
        pan.commit("EDA demo: exported rules")
        print("Within about 30 s EDA should show Exported %d, Eligible %d, policy fw-palo-alto, and %s"
              " UNSUPPORTED (IDENTITY_UNRESOLVED: group eda-red-1 is HOST_MEMBER_NOT_SUPPORTED)."
              % (len(RULE_SET), len(RULE_SET) - 1, RULE_SET[-1][0]))
    else:
        print("Staged, not committed. Review in the PAN UI, then Commit.")


def remove(pan):
    if pan.pending():
        raise SystemExit(PENDING)
    for kind, name, xpath, _ in reversed(objects()):
        ok, body = pan.config("delete", xpath)
        print("  delete %-14s %-23s %s" % (kind, name, "ok" if ok or "No such node" in body else body[:200]))
    pan.commit("EDA demo: remove exported rules")


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "add"
    if mode == "show":
        show()
        return
    if mode not in ("check", "add", "stage", "remove", "revert"):
        raise SystemExit(__doc__)
    pan = PAN()
    if mode == "check":
        check(pan)
    elif mode == "revert":
        revert(pan)
    elif mode == "remove":
        remove(pan)
    else:
        show()
        add(pan, commit=(mode == "add"))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Hybrid WATCH demo driver. Runs on k0r4; scripts/fw-demo.sh copies it there.

Talks to the Palo Alto through the XML API only, with the credentials of the
palo-alto Firewall's Secret, and to EDA through kubectl. Never prints a
secret.

  baseline     back to the start: no AssociationPolicies for the demo groups,
               no EDA demo or fixture objects on the PAN (lab-untagged and
               allow-all stay), no registered IPs; test hosts ready
  rules        layer 1 (PAN): groups, service, export tag and three exported rules
  associate    layer 2 (EDA): AssociationPolicies eda-red, eda-blue, eda-host2
  watch-rule   layer 3 (PAN): tags, dynamic group eda-watched, rule EDA-WATCH-HOST2
  tag IP       layer 4 (PAN runtime): register IP with tag eda-security-watch, no commit
  untag IP     unregister it
  watch-allow  what if: set EDA-WATCH-HOST2 to allow and see the collector warn
               (watch-rule puts it back to deny)
  test         data path from 10.31.1.10 and 10.31.1.11, PAN sessions, leaf PBR
  report       the policy report as EDA has it
  all          baseline, rules, associate, watch-rule, tag 10.31.1.10, test, untag, baseline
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
import xml.etree.ElementTree as ET

NS = "clab-srl-leaf-spine-dcgw"
K = ["kubectl", "--context", "admin@eda-compute-cluster"]
V = "/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys1']"
RULES = V + "/rulebase/security/rules"
WATCH_TAG = "eda-security-watch"
RED, RED_PEER, HOST2, BLUE = "10.31.1.10", "10.31.1.11", "10.31.13.2", "10.31.2.10"
ASSOCIATIONS = "/tmp/08-demo-associations.yaml"

DEMO_RULES = ["EDA-RED-to-BLUE-WEB", "EDA-RED-to-HOST2-WEB", "EDA-RED-to-HOST2-SSH", "EDA-RED-to-HOST2-DENY",
              "EDA-WATCH-HOST2"]
# Discovery fixtures from fw-pan-policy-fixtures.sh and the v1.8.8 WATCH spike.
FIXTURE_RULES = ["EDA-RED-to-BLUE-ALLOW", "EDA-RED-to-SECURE-ALLOW", "EDA-RED-to-GREEN-DENY", "eda-icmp-c1-c2",
                 "eda-deny-ssh-c1-c2", "eda-web-l4", "eda-appid-web", "eda-disabled", "eda-negated-src",
                 "EDA-WATCH-RED-HOST2"]
GROUPS = ["eda-red", "eda-blue", "eda-green", "eda-host2", "eda-watched", "web-servers", "dag-web",
          "EDA-RED", "EDA-BLUE", "EDA-GREEN", "EDA-SECURE"]
ADDRESSES = ["eda-red-subnet", "eda-blue-subnet", "eda-green-subnet", "eda-host2-subnet", "eda-red-client",
             "eda-blue-client", "eda-green-client", "eda-secure-prefix"]
SERVICE_GROUPS = ["svc-web"]
SERVICES = ["eda-tcp-web", "eda-tcp-ssh", "tcp-web", "tcp-8443"]
TAGS = ["eda-export-to-gbp", "eda-watch", WATCH_TAG, "web", "eda-colour-red", "eda-colour-blue",
        "eda-colour-green", "eda-colour-secure"]
ASSOCIATION_NAMES = ["eda-red", "eda-blue", "eda-green", "eda-host2"]

ctx = ssl._create_unverified_context()


def sh(cmd, check=False):
    r = subprocess.run(cmd, shell=isinstance(cmd, str), capture_output=True, text=True)
    if check and r.returncode != 0:
        raise SystemExit("failed: %s\n%s" % (cmd if isinstance(cmd, str) else " ".join(cmd), r.stderr.strip()))
    return r.stdout


def kube(*args, check=True):
    return sh(K + list(args), check=check)


def kjson(*args):
    out = kube(*args, "-o", "json", check=False)
    return json.loads(out) if out.strip() else None


class PAN:
    def __init__(self):
        fw = kjson("-n", NS, "get", "firewall.firewall.eda.labs", "palo-alto")
        self.url = fw["spec"]["management"]["url"].rstrip("/") + "/api/"
        sec = kjson("-n", NS, "get", "secret", fw["spec"]["management"]["secretRef"])["data"]
        body = self.call({"type": "keygen", "user": base64.b64decode(sec["username"]).decode(),
                          "password": base64.b64decode(sec["password"]).decode()}, keyed=False)
        m = re.search(r"<key>([^<]+)</key>", body)
        if not m:
            raise SystemExit("PAN keygen failed")
        self.key = m.group(1)

    def call(self, params, keyed=True):
        if keyed:
            params = dict(params, key=self.key)
        data = urllib.parse.urlencode(params).encode()
        with urllib.request.urlopen(self.url, data=data, context=ctx, timeout=120) as r:
            return r.read().decode("utf-8", "replace")

    def ok(self, body):
        return 'status="success"' in body

    def set(self, xpath, element):
        body = self.call({"type": "config", "action": "set", "xpath": xpath, "element": element})
        if not self.ok(body):
            raise SystemExit("set %s: %s" % (xpath, msg(body)))

    def delete(self, xpath):
        body = self.call({"type": "config", "action": "delete", "xpath": xpath})
        return self.ok(body) or "No such node" in body

    def move_before(self, rule, dst):
        body = self.call({"type": "config", "action": "move", "xpath": RULES + "/entry[@name='%s']" % rule,
                          "where": "before", "dst": dst})
        if not self.ok(body):
            raise SystemExit("move %s: %s" % (rule, msg(body)))

    def get(self, xpath):
        return self.call({"type": "config", "action": "get", "xpath": xpath})

    def op(self, cmd):
        return self.call({"type": "op", "cmd": cmd})

    def uid(self, payload):
        body = self.call({"type": "user-id", "cmd": "<uid-message><version>2.0</version><type>update</type>"
                          "<payload>%s</payload></uid-message>" % payload})
        if not self.ok(body):
            raise SystemExit("user-id: %s" % msg(body))

    def version(self):
        m = re.search(r"<version>(\d+)</version>", self.op("<show><config><audit><info></info></audit></config></show>"))
        return m.group(1) if m else ""

    def commit(self, description):
        job = None
        for attempt in range(8):
            body = self.call({"type": "commit", "cmd": "<commit><description>%s</description></commit>" % description})
            m = re.search(r"<job>(\d+)</job>", body)
            if m:
                job = m.group(1)
                break
            if "no changes" in body.lower() or "There are no changes" in body:
                print("  commit: no changes")
                return True
            print("  commit busy, retrying: %s" % msg(body)[:160])
            time.sleep(15)
        if not job:
            raise SystemExit("commit never started")
        print("  commit job %s" % job, end="", flush=True)
        for _ in range(80):
            body = self.op("<show><jobs><id>%s</id></jobs></show>" % job)
            status = re.search(r"<status>([A-Z]+)</status>", body)
            if status and status.group(1) == "FIN":
                result = re.search(r"<result>([A-Z]+)</result>", body)
                print(" %s" % (result.group(1) if result else "?"))
                if not result or result.group(1) != "OK":
                    print("  " + " ".join(re.findall(r"<line>([^<]*)</line>", body))[:600])
                    return False
                return True
            print(".", end="", flush=True)
            time.sleep(5)
        print(" still running")
        return False


def msg(body):
    lines = re.findall(r"<(?:line|msg|member)>([^<]+)</", body)
    return " ".join(lines) or re.sub(r"\s+", " ", body)[:200]


def members(tag, values):
    return "<%s>%s</%s>" % (tag, "".join("<member>%s</member>" % v for v in values), tag)


def rule_xml(frm, to, src, dst, service, action, tags, description):
    return (members("from", [frm]) + members("to", [to]) + members("source", [src]) + members("destination", [dst])
            + members("source-user", ["any"]) + members("category", ["any"]) + members("application", ["any"])
            + members("service", [service]) + "<action>%s</action><log-end>yes</log-end>" % action
            + members("tag", tags) + "<description>%s</description>" % description)


# ---------------------------------------------------------------- report

def report():
    r = kjson("-n", NS, "get", "firewallpolicyreport", "palo-alto")
    if not r:
        print("  no report")
        return None
    s, st = r["spec"], r.get("status") or {}
    d = s.get("derived") or {}
    print("  report: health %s, config version %s, generation %s, exported %s, steered %s"
          % (s.get("sourceHealth"), s["snapshot"].get("policyRevision"), s.get("generation"),
             s["summary"].get("exported"), s["summary"].get("steered")))
    committed = st.get("derivedHash") == d.get("hash")
    print("  EDA status: generation %s, groupTags %s, translated %s, policy %s, steered %s, committed %s"
          % (st.get("generation"), st.get("groupTags"), st.get("translated"), st.get("policy") or "-",
             st.get("steered"), "yes" if committed else "no"))
    for g in s.get("groups") or []:
        print("   group %-10s %-12s %s" % (g["addressGroup"], g["state"], "; ".join(g.get("reasons") or [])))
    for e in (d.get("policy") or {}).get("entries") or []:
        port = e.get("destinationPortNumber") or ""
        print("   entry %-22s %s -> %s %s %s %s" % (e["rule"], e["sourceGroupTag"], e["destinationGroupTag"],
                                                  e.get("protocol") or "any", port, e["forward"]))
    for row in d.get("steering") or []:
        print("   steer %-16s %-8s %s -> %s %s" % (row["rule"], row["state"], row["source"].get("prefix", "-"),
                                                   row["destination"].get("prefix", "-"),
                                                   "via " + row["nextHop"] if row.get("nextHop") else ""))
        for x in (row.get("reasons") or []) + (row.get("warnings") or []):
            print("         " + x)
    return r


def wait_report(done, what, timeout=300):
    """Poll the report until done(report) and EDA committed it."""
    print("  waiting for EDA: %s" % what, end="", flush=True)
    end = time.time() + timeout
    while time.time() < end:
        r = kjson("-n", NS, "get", "firewallpolicyreport", "palo-alto")
        if r:
            s, st = r["spec"], r.get("status") or {}
            if s.get("generation") == "Rejected":
                print(" REJECTED")
                break
            if done(s) and st.get("derivedHash") == (s.get("derived") or {}).get("hash"):
                print(" done")
                return report()
        print(".", end="", flush=True)
        time.sleep(10)
    print(" timed out")
    return report()


def rows(s, state):
    return [r for r in ((s.get("derived") or {}).get("steering") or []) if r["state"] == state]


def entries(s):
    return len(((s.get("derived") or {}).get("policy") or {}).get("entries") or [])


# ---------------------------------------------------------------- modes

def prep():
    """Test hosts: a second RED address that is never watched, and web servers."""
    have = sh(["docker", "exec", "fw-client-pan-inside", "ip", "-4", "-o", "addr", "show", "dev", "eth1"])
    if RED_PEER not in have:
        sh(["docker", "exec", "fw-client-pan-inside", "ip", "addr", "add", RED_PEER + "/24", "dev", "eth1"], check=True)
    for c in ("fw-client-pan-outside", "fw-client-pan-inside-2"):
        if ":80 " not in sh(["docker", "exec", c, "sh", "-c", "ss -ltn"]):
            sh(["docker", "exec", "-d", c, "nginx"], check=True)
    print("  hosts: RED %s and %s on fw-client-pan-inside, web on host2 %s and BLUE %s" % (RED, RED_PEER, HOST2, BLUE))


def baseline(pan):
    print("== baseline")
    prep()
    names = [n for n in ASSOCIATION_NAMES if kube("-n", NS, "get", "associationpolicy.microsegmentation.eda.nokia.com", n,
                                                  "--ignore-not-found", "-o", "name", check=False).strip()]
    if names:
        kube("-n", NS, "delete", "associationpolicy.microsegmentation.eda.nokia.com", *names, "--wait=true")
        print("  deleted AssociationPolicies %s" % ", ".join(names))
        wait_report(lambda s: entries(s) == 0, "no policy entries without associations")
    reg = pan.op("<show><object><registered-ip><all></all></registered-ip></object></show>")
    for e in ET.fromstring(reg).iter("entry"):
        ip, tags = e.get("ip"), [m.text for m in e.findall("tag/member")]
        if ip and tags:
            pan.uid("<unregister><entry ip=\"%s\">%s</entry></unregister>" % (ip, members("tag", tags)))
            print("  unregistered %s %s" % (ip, ",".join(tags)))
    for name in DEMO_RULES + FIXTURE_RULES:
        pan.delete(RULES + "/entry[@name='%s']" % name)
    for name in GROUPS:
        pan.delete(V + "/address-group/entry[@name='%s']" % name)
    for name in ADDRESSES:
        pan.delete(V + "/address/entry[@name='%s']" % name)
    for name in SERVICE_GROUPS:
        pan.delete(V + "/service-group/entry[@name='%s']" % name)
    for name in SERVICES:
        pan.delete(V + "/service/entry[@name='%s']" % name)
    for name in TAGS:
        pan.delete(V + "/tag/entry[@name='%s']" % name)
    left = [e.get("name") for e in ET.fromstring(pan.get(RULES)).iter("entry") if e.find("from") is not None]
    print("  PAN rules left: %s" % ", ".join(left))
    if pan.commit("EDA demo baseline"):
        wait_report(lambda s: s["summary"].get("exported", 0) == 0 and s["summary"].get("steered", 0) == 0,
                    "no exported rules")
    leaf_pbr()


def rules(pan):
    print("== layer 1: PAN groups and exported rules")
    pan.set(V + "/tag/entry[@name='eda-export-to-gbp']",
            "<color>color3</color><comments>EDA exports this rule to the fabric microsegmentation policy</comments>")
    for name, prefix, what in (("eda-red-subnet", "10.31.1.0/24", "RED IRB subnet, VNET fw-pan-inside"),
                               ("eda-blue-subnet", "10.31.2.0/24", "BLUE IRB subnet, VNET fw-pan-outside"),
                               ("eda-host2-subnet", "10.31.13.0/30", "host2 routed subnet, VNET fw-pan-inside")):
        pan.set(V + "/address/entry[@name='%s']" % name, "<ip-netmask>%s</ip-netmask><description>%s</description>" % (prefix, what))
    for group, obj in (("eda-red", "eda-red-subnet"), ("eda-blue", "eda-blue-subnet"), ("eda-host2", "eda-host2-subnet")):
        pan.set(V + "/address-group/entry[@name='%s']" % group, members("static", [obj]))
    pan.set(V + "/service/entry[@name='eda-tcp-web']", "<protocol><tcp><port>80,443</port></tcp></protocol>")
    pan.set(V + "/service/entry[@name='eda-tcp-ssh']", "<protocol><tcp><port>22</port></tcp></protocol>")
    exported = ["eda-export-to-gbp"]
    for name, frm, to, src, dst, svc, action, desc in (
            ("EDA-RED-to-BLUE-WEB", "inside", "outside", "eda-red", "eda-blue", "eda-tcp-web", "allow", "RED may reach BLUE on the web ports"),
            ("EDA-RED-to-HOST2-WEB", "inside", "inside", "eda-red", "eda-host2", "eda-tcp-web", "allow", "RED may reach host2 on the web ports"),
            ("EDA-RED-to-HOST2-SSH", "inside", "inside", "eda-red", "eda-host2", "eda-tcp-ssh", "deny", "RED may not SSH to host2")):
        pan.set(RULES + "/entry[@name='%s']" % name, rule_xml(frm, to, src, dst, svc, action, exported, desc))
        pan.move_before(name, "lab-untagged")
    before = report_revision()
    if pan.commit("EDA demo layer 1: exported rules"):
        wait_report(lambda s: s["snapshot"].get("policyRevision") != before and s["summary"].get("exported") == 3,
                    "three exported rules, GroupTags derived")


def associate():
    print("== layer 2: EDA AssociationPolicies")
    print("  " + kube("apply", "-f", ASSOCIATIONS).strip().replace("\n", "\n  "))
    wait_report(lambda s: entries(s) == 5, "fw-palo-alto built with 5 entries")


def watch_rule(pan):
    print("== layer 3: PAN watch rule")
    pan.set(V + "/tag/entry[@name='eda-watch']",
            "<color>color6</color><comments>EDA steers this rule's traffic through the firewall (WATCH)</comments>")
    pan.set(V + "/tag/entry[@name='%s']" % WATCH_TAG,
            "<color>color1</color><comments>Runtime tag on a workload IP under watch</comments>")
    pan.set(V + "/address-group/entry[@name='eda-watched']",
            "<dynamic><filter>'%s'</filter></dynamic><description>Workloads under watch</description>" % WATCH_TAG)
    pan.set(RULES + "/entry[@name='EDA-WATCH-HOST2']",
            rule_xml("inside", "inside", "eda-watched", "eda-host2", "any", "deny", ["eda-watch"],
                     "Watched workloads to host2 go through this firewall; what the rules above allow, nothing else"))
    pan.move_before("EDA-WATCH-HOST2", "lab-untagged")
    before = report_revision()
    if pan.commit("EDA demo layer 3: watch rule"):
        wait_report(lambda s: s["snapshot"].get("policyRevision") != before and
                    len(rows(s, "ARMED")) + len(rows(s, "STEERED")) >= 1 and
                    not any(r.get("warnings") for r in rows(s, "STEERED")), "EDA-WATCH-HOST2 armed or steered, no warnings")


def watch_allow(pan):
    print("== what if: EDA-WATCH-HOST2 action allow (the guard)")
    pan.set(RULES + "/entry[@name='EDA-WATCH-HOST2']", "<action>allow</action>")
    before = report_revision()
    if pan.commit("EDA demo: watch rule falls through to allow"):
        wait_report(lambda s: s["snapshot"].get("policyRevision") != before and
                    any(r.get("warnings") for r in rows(s, "STEERED")), "a watch warning")


def tag(pan, ip):
    print("== tag %s %s (runtime, no commit)" % (ip, WATCH_TAG))
    pan.uid("<register><entry ip=\"%s\">%s</entry></register>" % (ip, members("tag", [WATCH_TAG])))
    wait_report(lambda s: any(r["source"].get("prefix") == ip + "/32" for r in rows(s, "STEERED")), "%s steered" % ip)
    leaf_pbr()


def untag(pan, ip):
    print("== untag %s" % ip)
    pan.uid("<unregister><entry ip=\"%s\">%s</entry></unregister>" % (ip, members("tag", [WATCH_TAG])))
    wait_report(lambda s: not any(r["source"].get("prefix") == ip + "/32" for r in rows(s, "STEERED")), "%s released" % ip)
    leaf_pbr()


def report_revision():
    r = kjson("-n", NS, "get", "firewallpolicyreport", "palo-alto")
    return ((r or {}).get("spec") or {}).get("snapshot", {}).get("policyRevision")


def leaf():
    for name in sh(["docker", "ps", "--format", "{{.Names}}"]).split():
        if name.endswith("srl-leaf-1"):
            return name
    return None


def leaf_pbr():
    out = sh(["docker", "exec", leaf(), "sr_cli", "-d",
              "info from running network-instance fw-pan-inside-vrf policy-forwarding"])
    pols = sorted(set(re.findall(r"policy (fw-steer-\S+)", out)))
    matches = sorted(set(re.findall(r"prefix (\S+)", out)))
    print("  srl-leaf-1 policy-forwarding: %s" % (", ".join(pols) or "none"), ("(%s)" % " ".join(matches)) if matches else "")


def tcp_probe(src, dst, port):
    start = time.time()
    r = subprocess.run(["docker", "exec", "fw-client-pan-inside", "nc", "-z", "-w", "3", "-s", src, dst, str(port)],
                       capture_output=True, text=True)
    if r.returncode == 0:
        return "open"
    return "dropped" if time.time() - start > 2.5 else "refused by host"


def test(pan):
    print("== data path")
    for src in (RED, RED_PEER):
        web = sh(["docker", "exec", "fw-client-pan-inside", "curl", "-s", "-o", "/dev/null", "-w", "%{http_code}",
                  "--max-time", "4", "--interface", src, "http://%s/" % HOST2]) or "000"
        ping = sh(["docker", "exec", "fw-client-pan-inside", "ping", "-c", "3", "-W", "1", "-I", src, HOST2])
        loss = re.search(r"(\d+)% packet loss", ping)
        print("  %s -> host2 %s: http %s, ssh %s, ping %s%% loss" % (src, HOST2, web, tcp_probe(src, HOST2, 22),
                                                                   loss.group(1) if loss else "?"))
    web = sh(["docker", "exec", "fw-client-pan-inside", "curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "4",
              "--interface", RED, "http://%s/" % BLUE]) or "000"
    ping = re.search(r"(\d+)% packet loss", sh(["docker", "exec", "fw-client-pan-inside", "ping", "-c", "3", "-W", "1", "-I", RED, BLUE]))
    print("  %s -> BLUE %s: http %s, ping %s%% loss (through the PAN, inside to outside)" % (RED, BLUE, web, ping.group(1) if ping else "?"))
    sessions = pan.op("<show><session><all><filter><destination>%s</destination></filter></all></session></show>" % HOST2)
    seen = set()
    for e in ET.fromstring(sessions).iter("entry"):
        key = (e.findtext("source"), e.findtext("dport"), e.findtext("application"), e.findtext("rule") or e.findtext("security-rule"))
        if key[0] and key not in seen:
            seen.add(key)
            print("  PAN session %s -> %s:%s app %s rule %s zone %s -> %s" % (key[0], HOST2, key[1], key[2], key[3],
                                                                              e.findtext("from"), e.findtext("to")))
    if not seen:
        print("  PAN sessions to host2: none")
    leaf_pbr()


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "report"
    ip = sys.argv[2] if len(sys.argv) > 2 else RED
    if mode == "report":
        report()
        return
    if mode == "associate":
        associate()
        return
    pan = PAN()
    if mode == "all":
        baseline(pan)
        rules(pan)
        associate()
        watch_rule(pan)
        tag(pan, RED)
        test(pan)
        untag(pan, RED)
        baseline(pan)
        return
    {"baseline": lambda: baseline(pan), "rules": lambda: rules(pan), "watch-rule": lambda: watch_rule(pan),
     "watch-allow": lambda: watch_allow(pan),
     "tag": lambda: tag(pan, ip), "untag": lambda: untag(pan, ip), "test": lambda: test(pan),
     "prep": prep}[mode]()


if __name__ == "__main__":
    main()

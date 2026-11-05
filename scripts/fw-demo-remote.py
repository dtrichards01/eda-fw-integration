#!/usr/bin/env python3
"""Hybrid WATCH demo driver. Runs on k0r4; scripts/fw-demo.sh copies it there.

Talks to the Palo Alto through the XML API only, with the credentials of the
palo-alto Firewall's Secret, and to EDA through kubectl. Never prints a
secret.

Hosts (fw-demo-hosts.clab.yml, all on srl-leaf-1 in VRF fw-pan-inside-vrf):
red-1 10.31.1.10 and red-2 10.31.1.11 (RED), blue-1 10.31.3.10 (BLUE),
green-1 10.31.4.10 (GREEN); outside 10.31.2.10 (fw-client-pan-outside),
behind the PAN.

  baseline     back to the start: no AssociationPolicies for the demo groups,
               no EDA demo or fixture objects on the PAN (lab-untagged and
               allow-all stay), no registered IPs; test hosts ready
  rules        layer 1 (PAN): groups, services, export tag and four exported rules
  associate    layer 2 (EDA): AssociationPolicies eda-red, eda-blue, eda-green
  watch-rule   layer 3 (PAN): tags, dynamic group eda-watched, rule EDA-WATCH-RED
  tag IP       layer 4 (PAN runtime): register IP (default red-1) with tag
               eda-security-watch, no commit
  untag IP     unregister it
  watch-allow  what if: set EDA-WATCH-RED to allow and see the collector warn
               (watch-rule puts it back to deny)
  test         data path from red-1, red-2 and blue-1, PAN sessions, leaf PBR
  report       the policy report as EDA has it
  all          baseline, rules, associate, watch-rule, tag red-1, test, untag, baseline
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
WATCH_RULE = "EDA-WATCH-RED"
ASSOCIATIONS = "/tmp/08-demo-associations.yaml"

HOSTS = {
    "red-1": ("fw-demo-red-1", "10.31.1.10"),
    "red-2": ("fw-demo-red-2", "10.31.1.11"),
    "blue-1": ("fw-demo-blue-1", "10.31.3.10"),
    "green-1": ("fw-demo-green-1", "10.31.4.10"),
    "outside": ("fw-client-pan-outside", "10.31.2.10"),
}
WEB_SERVERS = ["blue-1", "green-1", "outside"]

SUBNETS = (("eda-red-subnet", "10.31.1.0/24", "RED IRB subnet, VLAN fw-pan-inside", "eda-red"),
           ("eda-blue-subnet", "10.31.3.0/24", "BLUE IRB subnet, VLAN fw-pan-blue", "eda-blue"),
           ("eda-green-subnet", "10.31.4.0/24", "GREEN IRB subnet, VLAN fw-pan-green", "eda-green"))
EXPORTED = (("EDA-RED-to-BLUE-WEB", "eda-red", "eda-blue", "eda-tcp-web", "allow", "RED may reach BLUE on the web ports"),
            ("EDA-RED-to-BLUE-SSH", "eda-red", "eda-blue", "eda-tcp-ssh", "deny", "RED may not SSH to BLUE"),
            ("EDA-BLUE-to-GREEN-WEB", "eda-blue", "eda-green", "eda-tcp-web", "allow", "BLUE may reach GREEN on the web ports"),
            ("EDA-RED-to-GREEN-DENY", "eda-red", "eda-green", "any", "deny", "RED may not reach GREEN at all"))
ENTRIES = 6

DEMO_RULES = [r[0] for r in EXPORTED] + [WATCH_RULE]
# Older demo layouts and discovery fixtures, removed by baseline too.
FIXTURE_RULES = ["EDA-RED-to-HOST2-WEB", "EDA-RED-to-HOST2-SSH", "EDA-RED-to-HOST2-DENY", "EDA-WATCH-HOST2",
                 "EDA-RED-to-BLUE-ALLOW", "EDA-RED-to-SECURE-ALLOW", "eda-icmp-c1-c2",
                 "eda-deny-ssh-c1-c2", "eda-web-l4", "eda-appid-web", "eda-disabled", "eda-negated-src",
                 "EDA-WATCH-RED-HOST2", "EDA-BLUE-to-RED1-SSH"]
GROUPS = ["eda-red", "eda-blue", "eda-green", "eda-host2", "eda-watched", "web-servers", "dag-web",
          "EDA-RED", "EDA-BLUE", "EDA-GREEN", "EDA-SECURE", "eda-red-1"]
ADDRESSES = ["eda-red-subnet", "eda-blue-subnet", "eda-green-subnet", "eda-host2-subnet", "eda-red-client",
             "eda-blue-client", "eda-green-client", "eda-secure-prefix", "eda-red-1-ip"]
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


def rule_xml(src, dst, service, action, tags, description):
    """An intrazone inside-to-inside rule; src and dst are lists of groups."""
    return (members("from", ["inside"]) + members("to", ["inside"]) + members("source", src) + members("destination", dst)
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
    for rule in s.get("rules") or []:
        if rule.get("classification") in ("UNSUPPORTED", "NGFW_REQUIRED") or rule.get("reasons"):
            print("   rule  %-22s %s %s" % (rule["name"], rule.get("classification"), "; ".join(rule.get("reasons") or [])))
    for e in (d.get("policy") or {}).get("entries") or []:
        port = e.get("destinationPortNumber") or ""
        print("   entry %-22s %s -> %s %s %s %s" % (e["rule"], e["sourceGroupTag"], e["destinationGroupTag"],
                                                  e.get("protocol") or "any", port, e["forward"]))
    for row in d.get("steering") or []:
        print("   steer %-14s %-8s %s -> %s %s" % (row["rule"], row["state"], row["source"].get("prefix", "-"),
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


def report_revision():
    r = kjson("-n", NS, "get", "firewallpolicyreport", "palo-alto")
    return ((r or {}).get("spec") or {}).get("snapshot", {}).get("policyRevision")


# ---------------------------------------------------------------- modes

def prep():
    """The demo hosts are up and the web servers listen on port 80."""
    missing = [n for n, (c, _) in HOSTS.items()
               if sh(["docker", "inspect", "-f", "{{.State.Running}}", c]).strip() != "true"]
    if missing:
        raise SystemExit("hosts not running: %s (run: bash scripts/fw-demo-hosts.sh deploy)" % ", ".join(missing))
    for n in WEB_SERVERS:
        c = HOSTS[n][0]
        if ":80 " not in sh(["docker", "exec", c, "sh", "-c", "ss -ltn"]):
            sh(["docker", "exec", "-d", c, "nginx"], check=True)
    print("  hosts: " + ", ".join("%s %s" % (n, ip) for n, (_, ip) in HOSTS.items()) + "; web on " + ", ".join(WEB_SERVERS))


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
    for name, prefix, what, group in SUBNETS:
        pan.set(V + "/address/entry[@name='%s']" % name, "<ip-netmask>%s</ip-netmask><description>%s</description>" % (prefix, what))
        pan.set(V + "/address-group/entry[@name='%s']" % group, members("static", [name]))
    pan.set(V + "/service/entry[@name='eda-tcp-web']", "<protocol><tcp><port>80,443</port></tcp></protocol>")
    pan.set(V + "/service/entry[@name='eda-tcp-ssh']", "<protocol><tcp><port>22</port></tcp></protocol>")
    for name, src, dst, svc, action, desc in EXPORTED:
        pan.set(RULES + "/entry[@name='%s']" % name, rule_xml([src], [dst], svc, action, ["eda-export-to-gbp"], desc))
        pan.move_before(name, "lab-untagged")
    before = report_revision()
    if pan.commit("EDA demo layer 1: exported rules"):
        wait_report(lambda s: s["snapshot"].get("policyRevision") != before and s["summary"].get("exported", 0) >= len(EXPORTED)
                    and entries(s) == ENTRIES,
                    "%d exported rules, GroupTags and fw-palo-alto (%d entries, not attached yet) derived" % (len(EXPORTED), ENTRIES))


def colour_states(s):
    return [g.get("state") for g in s.get("groups") or [] if g.get("addressGroup") in ("eda-red", "eda-blue", "eda-green")]


def associate():
    print("== layer 2: EDA AssociationPolicies")
    print("  " + kube("apply", "-f", ASSOCIATIONS).strip().replace("\n", "\n  "))
    wait_report(lambda s: entries(s) == ENTRIES and colour_states(s) == ["RESOLVED"] * 3,
                "eda-red, eda-blue and eda-green attached and RESOLVED; fw-palo-alto now matches traffic")


def watch_rule(pan):
    print("== layer 3: PAN watch rule")
    pan.set(V + "/tag/entry[@name='eda-watch']",
            "<color>color6</color><comments>EDA steers this rule's traffic through the firewall (WATCH)</comments>")
    pan.set(V + "/tag/entry[@name='%s']" % WATCH_TAG,
            "<color>color1</color><comments>Runtime tag on a workload IP under watch</comments>")
    pan.set(V + "/address-group/entry[@name='eda-watched']",
            "<dynamic><filter>'%s'</filter></dynamic><description>Workloads under watch</description>" % WATCH_TAG)
    pan.set(RULES + "/entry[@name='%s']" % WATCH_RULE,
            rule_xml(["eda-watched"], ["eda-blue", "eda-green"], "any", "deny", ["eda-watch"],
                     "Watched workloads to BLUE and GREEN go through this firewall: what the rules above allow, nothing else"))
    pan.move_before(WATCH_RULE, "lab-untagged")
    before = report_revision()
    if pan.commit("EDA demo layer 3: watch rule"):
        wait_report(lambda s: s["snapshot"].get("policyRevision") != before and
                    len(rows(s, "ARMED")) + len(rows(s, "STEERED")) >= 1 and
                    not any(r.get("warnings") for r in rows(s, "STEERED")), "%s armed or steered, no warnings" % WATCH_RULE)


def watch_allow(pan):
    print("== what if: %s action allow (the guard)" % WATCH_RULE)
    pan.set(RULES + "/entry[@name='%s']" % WATCH_RULE, "<action>allow</action>")
    before = report_revision()
    if pan.commit("EDA demo: watch rule falls through to allow"):
        wait_report(lambda s: s["snapshot"].get("policyRevision") != before and
                    any(r.get("warnings") for r in rows(s, "STEERED")), "a watch warning")


def steered(s, ip):
    return any(r["source"].get("prefix") == ip + "/32" for r in rows(s, "STEERED"))


def tag(pan, ip):
    print("== tag %s %s (runtime, no commit)" % (ip, WATCH_TAG))
    pan.uid("<register><entry ip=\"%s\">%s</entry></register>" % (ip, members("tag", [WATCH_TAG])))
    wait_report(lambda s: steered(s, ip), "%s steered" % ip)
    leaf_pbr()


def untag(pan, ip):
    print("== untag %s" % ip)
    pan.uid("<unregister><entry ip=\"%s\">%s</entry></unregister>" % (ip, members("tag", [WATCH_TAG])))
    wait_report(lambda s: not steered(s, ip), "%s released" % ip)
    leaf_pbr()


def leaf_pbr():
    out = sh(["docker", "exec", "srl-leaf-1", "sr_cli", "-d",
              "info from running network-instance fw-pan-inside-vrf policy-forwarding"])
    pols = sorted(set(re.findall(r"policy (fw-steer-\S+)", out)))
    matches = sorted(set(re.findall(r"prefix (\S+)", out)))
    print("  srl-leaf-1 policy-forwarding: %s" % (", ".join(pols) or "none"), ("(%s)" % " ".join(matches)) if matches else "")


def tcp_probe(container, dst, port):
    start = time.time()
    r = subprocess.run(["docker", "exec", container, "nc", "-z", "-w", "3", dst, str(port)], capture_output=True, text=True)
    if r.returncode == 0:
        return "open"
    return "dropped" if time.time() - start > 2.5 else "refused by host"


def probe(src, dst, ssh=False):
    c, sip = HOSTS[src]
    dip = HOSTS[dst][1]
    web = sh(["docker", "exec", c, "curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "4",
              "http://%s/" % dip]) or "000"
    loss = re.search(r"(\d+)% packet loss", sh(["docker", "exec", c, "ping", "-c", "3", "-W", "1", dip]))
    extra = ", ssh %s" % tcp_probe(c, dip, 22) if ssh else ""
    print("  %-7s %-10s -> %-7s %-10s http %s%s, ping %s%% loss" % (src, sip, dst, dip, web, extra,
                                                                  loss.group(1) if loss else "?"))


def pan_log(pan, ip, since):
    query = "( addr.src in %s ) and ( receive_time geq '%s' )" % (ip, since)
    job = re.search(r"<job>(\d+)</job>", pan.call({"type": "log", "log-type": "traffic", "nlogs": "100", "query": query}))
    if not job:
        return {}
    body = ""
    for _ in range(15):
        body = pan.call({"type": "log", "action": "get", "job-id": job.group(1)})
        if "<status>FIN</status>" in body:
            break
        time.sleep(2)
    hits = {}
    for e in ET.fromstring(body).iter("entry"):
        key = (e.findtext("dst"), e.findtext("dport") if e.findtext("proto") == "tcp" else "", e.findtext("app"),
               e.findtext("action"), e.findtext("rule"))
        if key[0]:
            hits[key] = hits.get(key, 0) + 1
    return hits


def traffic_log(pan, src, since):
    """What the PAN saw from src since a PAN time. Logs arrive up to a minute late."""
    ip = HOSTS[src][1]
    hits, last = {}, None
    for _ in range(12):
        hits = pan_log(pan, ip, since)
        if hits and hits == last:
            break
        last = hits
        time.sleep(10)
    if not hits:
        print("  PAN traffic log from %s %s: nothing, the PAN never saw it" % (src, ip))
        return
    print("  PAN traffic log from %s %s:" % (src, ip))
    for (dst, port, app, action, rule), n in sorted(hits.items()):
        name = next((h for h, (_, a) in HOSTS.items() if a == dst), dst)
        print("    -> %-7s %-13s app %-15s %-5s rule %s" % (name, dst + (":" + port if port else ""), app, action, rule))


def pan_time(pan):
    m = re.search(r"<result>([^<]+)</result>", pan.op("<show><clock></clock></show>"))
    t = time.strptime(" ".join(m.group(1).split()[1:4] + m.group(1).split()[-1:]), "%b %d %H:%M:%S %Y")
    return time.strftime("%Y/%m/%d %H:%M:%S", t)


def test(pan):
    print("== data path")
    since = pan_time(pan)
    for src in ("red-1", "red-2"):
        probe(src, "blue-1", ssh=True)
        probe(src, "green-1")
        probe(src, "outside")
    probe("blue-1", "green-1")
    for src in ("red-1", "red-2"):
        traffic_log(pan, src, since)
    leaf_pbr()


def target(arg):
    return HOSTS[arg][1] if arg in HOSTS else arg


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "report"
    ip = target(sys.argv[2]) if len(sys.argv) > 2 else HOSTS["red-1"][1]
    if mode == "report":
        report()
        return
    if mode == "associate":
        associate()
        return
    if mode == "prep":
        prep()
        return
    pan = PAN()
    if mode == "all":
        baseline(pan)
        rules(pan)
        associate()
        test(pan)
        watch_rule(pan)
        tag(pan, ip)
        test(pan)
        untag(pan, ip)
        baseline(pan)
        return
    {"baseline": lambda: baseline(pan), "rules": lambda: rules(pan), "watch-rule": lambda: watch_rule(pan),
     "watch-allow": lambda: watch_allow(pan), "tag": lambda: tag(pan, ip), "untag": lambda: untag(pan, ip),
     "test": lambda: test(pan)}[mode]()


if __name__ == "__main__":
    main()

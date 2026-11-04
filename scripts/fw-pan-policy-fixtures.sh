#!/bin/bash
# Palo Alto policy discovery test content in vsys1, through the XML API.
#   apply  tags, addresses, groups, services, seven rules above allow-all, one commit, register client2 in tag web
#   colour test plan v0.18 taxonomy: eda-colour-* tags, tagged address objects, EDA-* dynamic groups,
#          three EDA-RED-to-* rules at the top of the rulebase, one commit
#   readdress  point the address objects and the registered web IP at the
#          firewall-only clients in clab-srl-leaf-spine-dcgw (rules untouched), one commit
#   align  firewall app v1.8.3 rules: static groups eda-red, eda-blue, eda-green of
#          the zone /24s, RED to BLUE and RED to GREEN use them; RED to SECURE keeps
#          the upper-case groups and is rejected, one commit
#   commit commit the candidate only
#   show   read back the rule order and the dynamic group members
# Rules sit above allow-all. Only eda-deny-ssh-c1-c2 changes traffic: SSH client1 to client2 is denied.
# Addresses are the firewall-only clients: client1 is fw-client-pan-inside
# 10.31.1.10, client2 is fw-client-pan-outside 10.31.2.10, GREEN is
# fw-client-fg-inside 10.21.1.10.
set -eu
MODE="${1:-show}"
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "MODE=$MODE bash -s" << 'REMOTE'
python3 - << 'PY'
import os, re, ssl, time, urllib.parse, urllib.request
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
KEYGEN = {}
def fetch(params):
    return urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=300).read().decode("utf-8", "replace")
def call(params):
    global key
    if params.get("type") == "keygen":
        KEYGEN.update(params)
    body = fetch(params)
    if 'status="unauth"' in body and "key" in params and KEYGEN:
        key = re.search(r"<key>([^<]+)</key>", fetch(KEYGEN)).group(1)
        body = fetch(dict(params, key=key))
    return body
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
sq = lambda t, n=300: re.sub(r"\s+", " ", t)[:n]
V = "/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys1']"
RULES = V + "/rulebase/security/rules"
TAG = "<tag><member>eda-export-to-gbp</member></tag>"

def members(name, values):
    return "<%s>%s</%s>" % (name, "".join("<member>%s</member>" % v for v in values), name)

def rule(src, dst, app, svc, action, frm="inside", to="outside", extra="", tag=True):
    return (members("from", [frm]) + members("to", [to]) + members("source", src) + members("destination", dst)
            + members("source-user", ["any"]) + members("category", ["any"]) + members("application", app)
            + members("service", svc) + members("source-hip", ["any"]) + members("destination-hip", ["any"])
            + "<action>%s</action>" % action + extra + (TAG if tag else ""))

OBJECTS = [
    (V + "/tag/entry[@name='eda-export-to-gbp']", "<color>color3</color><comments>EDA exports this rule to fabric policy</comments>"),
    (V + "/tag/entry[@name='web']", "<color>color5</color>"),
    (V + "/address/entry[@name='client1']", "<ip-netmask>10.31.1.10/32</ip-netmask>"),
    (V + "/address/entry[@name='client2']", "<ip-netmask>10.31.2.10/32</ip-netmask>"),
    (V + "/address-group/entry[@name='web-servers']", members("static", ["client2"])),
    (V + "/address-group/entry[@name='dag-web']", "<dynamic><filter>'web'</filter></dynamic>"),
    (V + "/service/entry[@name='tcp-22']", "<protocol><tcp><port>22</port></tcp></protocol>"),
    (V + "/service/entry[@name='tcp-web']", "<protocol><tcp><port>80,443</port></tcp></protocol>"),
    (V + "/service-group/entry[@name='svc-web']", members("members", ["tcp-web"])),
]
FIXTURES = [
    ("eda-icmp-c1-c2", rule(["client1"], ["client2"], ["ping"], ["application-default"], "allow")),
    ("eda-deny-ssh-c1-c2", rule(["client1"], ["client2"], ["any"], ["tcp-22"], "deny")),
    ("eda-web-l4", rule(["client1"], ["web-servers"], ["any"], ["svc-web"], "allow")),
    ("eda-appid-web", rule(["client1"], ["dag-web"], ["web-browsing"], ["application-default"], "allow")),
    ("eda-disabled", rule(["client1"], ["client2"], ["any"], ["tcp-web"], "allow", extra="<disabled>yes</disabled>")),
    ("eda-negated-src", rule(["client1"], ["client2"], ["any"], ["tcp-22"], "allow", extra="<negate-source>yes</negate-source>")),
    ("lab-untagged", rule(["client2"], ["client1"], ["any"], ["tcp-22"], "allow", frm="outside", to="inside", tag=False)),
]

COLOURS = [("red", "color1", "eda-red-client", "10.31.1.10/32"), ("blue", "color3", "eda-blue-client", "10.31.2.10/32"),
           ("green", "color2", "eda-green-client", "10.21.1.10/32"), ("secure", "color6", "eda-secure-prefix", "10.31.2.0/24")]
WEB_IP, OLD_WEB_IP = "10.31.2.10", "172.16.151.1"
COLOUR_OBJECTS = [(V + "/service/entry[@name='tcp-8443']", "<protocol><tcp><port>8443</port></tcp></protocol>")]
for colour, code, obj, ip in COLOURS:
    COLOUR_OBJECTS += [
        (V + "/tag/entry[@name='eda-colour-%s']" % colour, "<color>%s</color><comments>EDA %s security group</comments>" % (code, colour.upper())),
        (V + "/address/entry[@name='%s']" % obj, "<ip-netmask>%s</ip-netmask>" % ip + members("tag", ["eda-colour-" + colour])),
        (V + "/address-group/entry[@name='EDA-%s']" % colour.upper(), "<dynamic><filter>'eda-colour-%s'</filter></dynamic>" % colour),
    ]
COLOUR_FIXTURES = [
    ("EDA-RED-to-BLUE-ALLOW", rule(["EDA-RED"], ["EDA-BLUE"], ["any"], ["tcp-web"], "allow", extra="<description>Derive fabric GBP: RED -> BLUE Accept</description>")),
    ("EDA-RED-to-SECURE-ALLOW", rule(["EDA-RED"], ["EDA-SECURE"], ["any"], ["tcp-8443"], "allow", extra="<description>Derive fabric GBP: RED -> SECURE Accept</description>")),
    ("EDA-RED-to-GREEN-DENY", rule(["EDA-RED"], ["EDA-GREEN"], ["any"], ["any"], "deny", to="any", extra="<description>Derive fabric GBP: RED -> GREEN Drop</description>")),
]

def check(label, body):
    ok = 'status="success"' in body
    print("  %-34s %s" % (label, "ok" if ok else sq(body)))
    if not ok:
        raise SystemExit(1)

def show():
    body = call({"type": "config", "action": "get", "xpath": RULES, "key": key})
    print("rule order (candidate):", re.findall(r'<entry name="([^"]+)"', body))
    body = call({"type": "config", "action": "show", "xpath": RULES, "key": key})
    print("rule order (running):  ", re.findall(r'<entry name="([^"]+)"', body))
    dag = call({"type": "op", "cmd": "<show><object><dynamic-address-group><all></all></dynamic-address-group></object></show>", "key": key})
    print("dynamic groups:", sq(dag, 500))
    print("pending changes:", re.search(r"<result>([^<]*)</result>", call({"type": "op", "cmd": "<check><pending-changes></pending-changes></check>", "key": key})).group(1))

if os.environ["MODE"] == "apply":
    print("== objects")
    for xpath, element in OBJECTS:
        check(xpath.split("/")[-1], call({"type": "config", "action": "set", "xpath": xpath, "element": element, "key": key}))
    print("== rules")
    for name, element in FIXTURES:
        check(name, call({"type": "config", "action": "set", "xpath": RULES + "/entry[@name='%s']" % name, "element": element, "key": key}))
        check("move " + name, call({"type": "config", "action": "move", "xpath": RULES + "/entry[@name='%s']" % name,
                                    "where": "before", "dst": "allow-all", "key": key}))
if os.environ["MODE"] == "colour":
    print("== colour objects")
    for xpath, element in COLOUR_OBJECTS:
        check(xpath.split("/")[-1], call({"type": "config", "action": "set", "xpath": xpath, "element": element, "key": key}))
    print("== colour rules")
    for name, element in reversed(COLOUR_FIXTURES):
        check(name, call({"type": "config", "action": "set", "xpath": RULES + "/entry[@name='%s']" % name, "element": element, "key": key}))
        check("move " + name, call({"type": "config", "action": "move", "xpath": RULES + "/entry[@name='%s']" % name, "where": "top", "key": key}))
if os.environ["MODE"] == "readdress":
    print("== address objects")
    for xpath, element in OBJECTS + COLOUR_OBJECTS:
        if "/address/entry" in xpath:
            check(xpath.split("/")[-1], call({"type": "config", "action": "set", "xpath": xpath, "element": element, "key": key}))
ALIGNED = [("eda-red", "10.31.1.0/24"), ("eda-blue", "10.31.2.0/24"), ("eda-green", "10.21.1.0/24")]
ALIGNED_RULES = [("EDA-RED-to-BLUE-ALLOW", "eda-red", "eda-blue"), ("EDA-RED-to-GREEN-DENY", "eda-red", "eda-green")]
if os.environ["MODE"] == "align":
    print("== aligned groups")
    for group, prefix in ALIGNED:
        check(group + "-subnet", call({"type": "config", "action": "set", "xpath": V + "/address/entry[@name='%s-subnet']" % group,
                                       "element": "<ip-netmask>%s</ip-netmask><description>%s zone subnet, equal to its IRB</description>" % (prefix, group), "key": key}))
        check(group, call({"type": "config", "action": "set", "xpath": V + "/address-group/entry[@name='%s']" % group,
                           "element": members("static", [group + "-subnet"]), "key": key}))
    print("== aligned rules")
    for name, src, dst in ALIGNED_RULES:
        for field, value in (("source", src), ("destination", dst)):
            check("%s %s" % (name, field), call({"type": "config", "action": "edit", "xpath": RULES + "/entry[@name='%s']/%s" % (name, field),
                                                 "element": members(field, [value]), "key": key}))
if os.environ["MODE"] in ("apply", "commit", "colour", "readdress", "align"):
    print("== commit")
    key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
    r = call({"type": "commit", "cmd": "<commit><description>EDA policy discovery fixtures</description></commit>", "key": key})
    print(" ", sq(r))
    job = re.search(r"<job>(\d+)</job>", r)
    if job:
        for i in range(60):
            time.sleep(10)
            j = call({"type": "op", "cmd": "<show><jobs><id>%s</id></jobs></show>" % job.group(1), "key": key})
            st = re.search(r"<status>([^<]+)", j)
            if st and st.group(1) == "FIN":
                print("  job", job.group(1), re.search(r"<result>([^<]+)", j).group(1), "after %ds" % ((i + 1) * 10), sq(re.search(r"<details>(.*?)</details>", j, re.S).group(1) if "<details>" in j else "", 300))
                break
if os.environ["MODE"] == "wait":
    for i in range(90):
        key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
        jobs = call({"type": "op", "cmd": "<show><jobs><all></all></jobs></show>", "key": key})
        commits = [j for j in re.findall(r"<job>(.*?)</job>", jobs, re.S) if "<type>Commit</type>" in j]
        last = max(commits, key=lambda j: int(re.search(r"<id>(\d+)</id>", j).group(1)))
        f = lambda t: (re.search("<%s>([^<]*)</%s>" % (t, t), last) or [None, ""])[1]
        if f("status") == "FIN":
            print("commit job", f("id"), f("result"), "finished", f("tfin"), sq(f("line"), 200))
            break
        time.sleep(10)
def uid(action, ip):
    return ("<uid-message><version>2.0</version><type>update</type><payload><%s>"
            "<entry ip=\"%s\" persistent=\"1\"><tag><member>web</member></tag></entry>"
            "</%s></payload></uid-message>") % (action, ip, action)
if os.environ["MODE"] == "readdress":
    print("== unregister %s from tag web" % OLD_WEB_IP)
    print(" ", sq(call({"type": "user-id", "cmd": uid("unregister", OLD_WEB_IP), "key": key})))
if os.environ["MODE"] in ("apply", "readdress"):
    print("== register client2 %s in tag web" % WEB_IP)
    print(" ", sq(call({"type": "user-id", "cmd": uid("register", WEB_IP), "key": key})))
show()
PY
REMOTE

#!/bin/bash
# Read-only: capture Palo Alto XML API responses for the policy reader tests, and try each candidate
# config revision source. Writes firewall/internal/policy/testdata/pan/*.xml. No config change, no commit.
set -eu
OUT=/mnt/c/Users/darrenri/Projects/eda-fw-integration/firewall/internal/policy/testdata/pan
mkdir -p "$OUT"
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'ssh -i "$SSH" nokia@100.124.186.51 "rm -rf /tmp/panfix" 2>/dev/null || true; rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
rm -rf /tmp/panfix && mkdir -p /tmp/panfix
python3 - << 'PY'
import hashlib, re, ssl, time, urllib.error, urllib.parse, urllib.request
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
def call(params):
    t = time.time()
    try:
        body = urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=300).read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "replace")
    return body, time.time() - t
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})[0]).group(1)
sq = lambda t, n=600: re.sub(r"\s+", " ", t)[:n]
V = "/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys1']"

def save(name, body):
    body = body.replace(key, "REDACTED")
    open("/tmp/panfix/%s.xml" % name, "w").write(body)
    return body

def cfg(name, xpath, action="show"):
    body, dt = call({"type": "config", "action": action, "xpath": xpath, "key": key})
    body = save(name, body)
    print("%-26s %5.1fs %7d bytes sha256 %s  %s" % (name, dt, len(body), hashlib.sha256(body.encode()).hexdigest()[:16], sq(body, 160)))

def op(name, cmd, n=600, keep=True):
    body, dt = call({"type": "op", "cmd": cmd, "key": key})
    if keep:
        body = save(name, body)
    print("== %s (%.1fs, %d bytes)\n   %s" % (name, dt, len(body), sq(body, n)))
    return body

print("== committed policy objects (action=show is the running config)")
cfg("rules", V + "/rulebase/security/rules")
cfg("tags", V + "/tag")
cfg("address", V + "/address")
cfg("address-group", V + "/address-group")
cfg("service", V + "/service")
cfg("service-group", V + "/service-group")
cfg("zone", V + "/zone")
cfg("rules-candidate", V + "/rulebase/security/rules", action="get")
cfg("shared", "/config/shared")
op("dag-runtime", "<show><object><dynamic-address-group><all></all></dynamic-address-group></object></show>", 300)
op("registered-ip", "<show><object><registered-ip><all></all></registered-ip></object></show>", 300)

print("\n== candidate revision sources")
op("rev-system-state", "<show><system><state><filter>cfg.general.*</filter></state></system></show>", 900)
op("rev-config-audit", "<show><config><audit><info></info></audit></config></show>", 900)
op("rev-commit-history", "<show><config><list><change-summary></change-summary></list></config></show>", 600, keep=False)
op("rev-config-list", "<show><config><list><audit-info></audit-info></list></config></show>", 600, keep=False)
jobs = op("jobs", "<show><jobs><all></all></jobs></show>", 200)
commits = [j for j in re.findall(r"<job>(.*?)</job>", jobs, re.S) if "<type>Commit</type>" in j]
f = lambda j, t: (re.search("<%s>([^<]*)</%s>" % (t, t), j) or [None, ""])[1]
last = sorted(commits, key=lambda j: int(f(j, "id")))[-3:]
print("   last commits:", [(f(j, "id"), f(j, "result"), f(j, "tfin")) for j in last])
whole, dt = call({"type": "config", "action": "show", "xpath": "/config", "key": key})
root = re.search(r"<config [^>]*>", whole)
print("== /config root element (%.1fs, %d bytes): %s" % (dt, len(whole), root.group(0) if root else sq(whole, 200)))
print("   whole running config sha256", hashlib.sha256(whole.encode()).hexdigest()[:16])

print("\n== error fixtures")
body, _ = call({"type": "config", "action": "show", "xpath": V + "/rulebase/security/rules", "key": "not-a-valid-key"})
save("err-unauthorised", body); print("   unauthorised:", sq(body, 200))
body, _ = call({"type": "config", "action": "show", "xpath": V + "/rulebase/security/rules/entry[@name='does-not-exist']", "key": key})
save("err-missing", body); print("   missing:", sq(body, 200))
PY
REMOTE
scp -q -i "$SSH" 'nokia@100.124.186.51:/tmp/panfix/*.xml' "$OUT/"
ls -la "$OUT"

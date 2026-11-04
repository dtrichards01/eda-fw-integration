#!/bin/bash
# Read-only: who is still queuing Palo Alto commits, and the running (not candidate) BGP and interface config.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
K="kubectl --context admin@eda-compute-cluster"
echo "== fwstatus pods anywhere"
$K get pods -A -o wide 2>/dev/null | grep -iE "fwstatus|firewall" | cut -c1-200
echo "== deployments mentioning fwstatus"
$K get deploy -A 2>/dev/null | grep -iE "fwstatus|firewall"
date -u
python3 - << 'PY'
import ssl, urllib.parse, urllib.request, re
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
def call(params):
    return urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=90).read().decode("utf-8", "replace")
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
op = lambda cmd: call({"type": "op", "cmd": cmd, "key": key})
sq = lambda t, n=1500: re.sub(r"\s+", " ", t)[:n]
for j in re.findall(r"<job>(.*?)</job>", op("<show><jobs><all></all></jobs></show>"), re.S):
    f = lambda t: (re.search("<%s>([^<]*)</%s>" % (t, t), j, re.S) or [None, ""])[1]
    if f("type") == "Commit" and int(f("id")) >= 4238:
        print(" job", f("id"), f("status"), "enq", f("tenq"), "user", f("user"))
print("== PAN clock", sq(op("<show><clock></clock></show>"), 200))
dev = "/config/devices/entry[@name='localhost.localdomain']"
show = lambda x: call({"type": "config", "action": "show", "xpath": x, "key": key})
print("== running ethernet1/1 ip", sq(show(dev + "/network/interface/ethernet/entry[@name='ethernet1/1']/layer3/ip"), 400))
print("== running peers", sq(show(dev + "/network/virtual-router/entry[@name='default']/protocol/bgp/peer-group/entry[@name='eda']/peer"), 1200))
print("== admin sessions", sq(op("<show><admins></admins></show>"), 800))
PY
REMOTE

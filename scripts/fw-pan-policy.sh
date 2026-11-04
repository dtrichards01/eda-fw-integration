#!/bin/bash
# Read-only: Palo Alto zones, security rules, and whether the stale /24s have left the running config.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
python3 - << 'PY'
import ssl, urllib.parse, urllib.request, re
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
def call(params):
    return urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=90).read().decode("utf-8", "replace")
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
sq = lambda t, n=2500: re.sub(r"\s+", " ", t)[:n]
v = "/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys1']"
print("== zones", sq(call({"type": "config", "action": "show", "xpath": v + "/zone", "key": key}), 800))
print("== security rules", sq(call({"type": "config", "action": "show", "xpath": v + "/rulebase/security", "key": key}), 2500))
dev = "/config/devices/entry[@name='localhost.localdomain']"
for i in ("ethernet1/1", "ethernet1/2"):
    t = call({"type": "config", "action": "show", "xpath": dev + "/network/interface/ethernet/entry[@name='%s']/layer3/ip" % i, "key": key})
    print("running", i, re.findall(r'entry name="([^"]+)"', t))
ids = re.findall(r"<id>(\d+)</id>", call({"type": "op", "cmd": "<show><jobs><pending></pending></jobs></show>", "key": key}))
print("queued commits", len(ids))
PY
REMOTE

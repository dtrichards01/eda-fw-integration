#!/bin/bash
# One-off: delete the pre-rebuild /24 addresses from Palo Alto ethernet1/1 and ethernet1/2 in the candidate.
# No commit here: a queued commit or the collector commits it.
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
dev = "/config/devices/entry[@name='localhost.localdomain']"
for port, stale in (("ethernet1/1", "10.31.1.1/24"), ("ethernet1/2", "10.31.2.1/24")):
    x = dev + "/network/interface/ethernet/entry[@name='%s']/layer3/ip/entry[@name='%s']" % (port, stale)
    print(port, stale, re.sub(r"\s+", " ", call({"type": "config", "action": "delete", "xpath": x, "key": key}))[:200])
    t = call({"type": "config", "action": "get", "xpath": dev + "/network/interface/ethernet/entry[@name='%s']/layer3/ip" % port, "key": key})
    print("  candidate now", re.findall(r'entry name="([^"]+)"', t))
print("pending changes", re.search(r"<result>([^<]*)</result>", call({"type": "op", "cmd": "<check><pending-changes></pending-changes></check>", "key": key})).group(1))
PY
REMOTE

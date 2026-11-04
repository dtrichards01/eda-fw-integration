#!/bin/bash
# Read-only: the last Palo Alto commit job errors, and the candidate interface and BGP peer config.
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
    return urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=30).read().decode("utf-8", "replace")
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
op = lambda cmd: call({"type": "op", "cmd": cmd, "key": key})
sq = lambda t, n=2500: re.sub(r"\s+", " ", t)[:n]
jobs = op("<show><jobs><all></all></jobs></show>")
commits = re.findall(r"<job>(.*?)</job>", jobs, re.S)
ids = []
for j in commits:
    if "<type>Commit</type>" in j:
        ids.append(re.search(r"<id>(\d+)</id>", j).group(1))
ids = sorted(set(ids), key=int)[-2:]
for i in ids:
    print("== commit job", i)
    print(" ", sq(op("<show><jobs><id>%s</id></jobs></show>" % i), 2500))
dev = "/config/devices/entry[@name='localhost.localdomain']"
get = lambda x: call({"type": "config", "action": "get", "xpath": x, "key": key})
print("== candidate ethernet1/1, 1/2")
for i in ("ethernet1/1", "ethernet1/2"):
    print(" ", sq(get(dev + "/network/interface/ethernet/entry[@name='%s']/layer3/ip" % i), 400))
print("== candidate bgp peers")
print(" ", sq(get(dev + "/network/virtual-router/entry[@name='default']/protocol/bgp/peer-group"), 2500))
print("== candidate router-id")
print(" ", sq(get(dev + "/network/virtual-router/entry[@name='default']/protocol/bgp/router-id"), 300))
PY
REMOTE

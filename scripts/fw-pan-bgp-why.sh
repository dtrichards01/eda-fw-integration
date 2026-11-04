#!/bin/bash
# Read-only: why Palo Alto BGP is not established. Collector log lines, and the PAN interface,
# virtual-router and BGP peer config read through the XML API (key never printed).
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
echo "== collector log (palo-alto)"
$K -n eda-system logs deploy/eda-fwstatus --since=30m 2>&1 | grep -iE "palo|pan|ethernet1" | tail -15 | cut -c1-300
python3 - << 'PY'
import ssl, urllib.parse, urllib.request, re
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
def call(params):
    url = B + "?" + urllib.parse.urlencode(params)
    return urllib.request.urlopen(url, context=ctx, timeout=30).read().decode("utf-8", "replace")
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
def get(xpath, action="get"):
    return call({"type": "config", "action": action, "xpath": xpath, "key": key})
def show(path):
    return call({"type": "op", "cmd": path, "key": key})
def squash(text, n=1500):
    text = re.sub(r"\s+", " ", text)
    return text[:n]
dev = "/config/devices/entry[@name='localhost.localdomain']"
print("== running ethernet1/1 and 1/2")
for i in ("ethernet1/1", "ethernet1/2"):
    print(" ", i, squash(get(dev + "/network/interface/ethernet/entry[@name='%s']" % i, "show"), 500))
print("== running virtual routers (names, interfaces, bgp)")
print(" ", squash(get(dev + "/network/virtual-router", "show"), 2500))
print("== bgp peer status")
print(" ", squash(show("<show><routing><protocol><bgp><peer></peer></bgp></protocol></routing></show>"), 2000))
print("== pending changes (candidate vs running)")
print(" ", squash(show("<check><pending-changes></pending-changes></check>"), 300))
PY
REMOTE

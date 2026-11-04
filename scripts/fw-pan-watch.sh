#!/bin/bash
# Read-only: collector Palo Alto log lines, PAN commit queue, running vs candidate address and peers, BGP state.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
K="kubectl --context admin@eda-compute-cluster"
echo "== collector (palo-alto, last 10m)"
$K -n eda-system logs deploy/eda-fwstatus --since=10m 2>&1 | grep -iE "palo" | tail -8 | cut -c1-260
python3 - << 'PY'
import ssl, urllib.parse, urllib.request, re
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
def call(params):
    return urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=90).read().decode("utf-8", "replace")
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
op = lambda cmd: call({"type": "op", "cmd": cmd, "key": key})
sq = lambda t: re.sub(r"\s+", " ", t)
pend = op("<show><jobs><pending></pending></jobs></show>")
ids = re.findall(r"<id>(\d+)</id>", pend)
print("== queued commits", len(ids), (ids[0] + ".." + ids[-1]) if ids else "")
print("pending changes", re.search(r"<result>([^<]*)</result>", op("<check><pending-changes></pending-changes></check>")).group(1))
dev = "/config/devices/entry[@name='localhost.localdomain']"
for action in ("show", "get"):
    label = "running" if action == "show" else "candidate"
    for i in ("ethernet1/1", "ethernet1/2"):
        t = call({"type": "config", "action": action, "xpath": dev + "/network/interface/ethernet/entry[@name='%s']/layer3/ip" % i, "key": key})
        print(label, i, re.findall(r'entry name="([^"]+)"', t))
    t = call({"type": "config", "action": action, "xpath": dev + "/network/virtual-router/entry[@name='default']/protocol/bgp/peer-group/entry[@name='eda']/peer", "key": key})
    peers = re.findall(r'<entry name="([^"]+)".*?<peer-as[^>]*>(\d+)</peer-as>.*?<peer-address[^>]*>\s*<ip[^>]*>([^<]+)</ip>', sq(t))
    print(label, "peers", peers)
t = op("<show><routing><protocol><bgp><peer></peer></bgp></protocol></routing></show>")
for e in re.findall(r"<entry (.*?)</entry>", t, re.S):
    g = lambda k: (re.search("<%s>([^<]*)</%s>" % (k, k), e) or [None, ""])[1]
    print("bgp", g("peer-address"), "as", g("remote-as"), g("status"))
t = op("<show><routing><route><type>bgp</type></route></routing></show>")
for e in re.findall(r"<entry>(.*?)</entry>", t, re.S):
    g = lambda k: (re.search("<%s>([^<]*)</%s>" % (k, k), e) or [None, ""])[1]
    print("route", g("destination"), "via", g("nexthop"))
PY
REMOTE

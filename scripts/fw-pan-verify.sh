#!/bin/bash
# Read-only: recent Palo Alto commit results, running interface addresses, BGP peers and routes.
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
op = lambda cmd: call({"type": "op", "cmd": cmd, "key": key})
sq = lambda t, n=1500: re.sub(r"\s+", " ", t)[:n]
rows = []
for j in re.findall(r"<job>(.*?)</job>", op("<show><jobs><all></all></jobs></show>"), re.S):
    f = lambda t: (re.search("<%s>([^<]*)</%s>" % (t, t), j, re.S) or [None, ""])[1]
    if f("type") == "Commit":
        rows.append((int(f("id")), f("status"), f("result"), f("tfin")))
for r in sorted(rows)[-24:]:
    if r[0] >= 4218:
        print(" commit", r)
fin = [r for r in sorted(rows) if r[1] == "FIN" and r[0] >= 4221]
if fin:
    d = op("<show><jobs><id>%d</id></jobs></show>" % fin[0][0])
    print(" first finished detail", sq(re.search(r"<details>(.*?)</details>", d, re.S).group(1) if "<details>" in d else d, 1200))
print("== running interfaces")
t = op("<show><interface>all</interface></show>")
for m in re.finditer(r"<entry><name>(ethernet1/[12])</name>.*?<ip>([^<]*)</ip>", t, re.S):
    print(" ", m.group(1), m.group(2))
print("== bgp peers")
t = op("<show><routing><protocol><bgp><peer></peer></bgp></protocol></routing></show>")
for e in re.findall(r"<entry (.*?)</entry>", t, re.S):
    g = lambda k: (re.search("<%s>([^<]*)</%s>" % (k, k), e) or [None, ""])[1]
    print("  peer", re.search(r'peer="([^"]+)"', e).group(1) if 'peer="' in e else "?", "addr", g("peer-address"), "as", g("remote-as"), "state", g("status"))
print("== bgp routes")
t = op("<show><routing><route><type>bgp</type></route></routing></show>")
for e in re.findall(r"<entry>(.*?)</entry>", t, re.S):
    g = lambda k: (re.search("<%s>([^<]*)</%s>" % (k, k), e) or [None, ""])[1]
    print("  ", g("destination"), "via", g("nexthop"), g("interface"))
PY
REMOTE

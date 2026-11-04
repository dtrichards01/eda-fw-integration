#!/bin/bash
# Read-only: Palo Alto job queue, unfinished jobs, and management plane load.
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
    return urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=60).read().decode("utf-8", "replace")
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
op = lambda cmd: call({"type": "op", "cmd": cmd, "key": key})
sq = lambda t, n=2500: re.sub(r"\s+", " ", t)[:n]
jobs = op("<show><jobs><all></all></jobs></show>")
alljobs = re.findall(r"<job>(.*?)</job>", jobs, re.S)
print("total jobs", len(alljobs))
for j in alljobs:
    st = re.search(r"<status>([^<]*)</status>", j)
    if st and st.group(1) != "FIN":
        f = lambda t: (re.search("<%s>([^<]*)</%s>" % (t, t), j) or [None, ""])[1]
        print(" unfinished", f("id"), f("type"), f("status"), f("result"), "enq", f("tenq"), "progress", f("progress"))
last = []
for j in alljobs:
    f = lambda t: (re.search("<%s>([^<]*)</%s>" % (t, t), j) or [None, ""])[1]
    last.append((int(f("id") or 0), f("type"), f("status"), f("result"), f("tfin")))
for r in sorted(last)[-8:]:
    print(" recent", r)
print("== pending jobs")
print(" ", sq(op("<show><jobs><pending></pending></jobs></show>"), 1500))
print("== mgmt load")
print(" ", sq(op("<show><system><resources></resources></system></show>"), 900))
print("== chassis ready")
print(" ", sq(op("<show><chassis-ready></chassis-ready></show>"), 300))
PY
REMOTE

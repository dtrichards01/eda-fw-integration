#!/bin/bash
# Read-only: Palo Alto management load, queued jobs, config locks, pending changes and whether the fixture tag exists.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
python3 - << 'PY'
import ssl, urllib.parse, urllib.request, re, time
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
def call(params):
    t = time.time()
    body = urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=120).read().decode("utf-8", "replace")
    return body, time.time() - t
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})[0]).group(1)
sq = lambda t, n=600: re.sub(r"\s+", " ", t)[:n]
op = lambda c: call({"type": "op", "cmd": c, "key": key})
for label, cmd in (("pending jobs", "<show><jobs><pending></pending></jobs></show>"),
                   ("config locks", "<show><config-locks></config-locks></show>"),
                   ("commit locks", "<show><commit-locks></commit-locks></show>"),
                   ("pending changes", "<check><pending-changes></pending-changes></check>")):
    b, dt = op(cmd)
    print("== %s (%.1fs)" % (label, dt), sq(b, 400))
b, dt = op("<show><system><resources></resources></system></show>")
m = re.search(r"load average: ([0-9., ]+)", b)
mem = re.search(r"MiB Mem :\s*([0-9.]+) total,\s*([0-9.]+) free", b)
swp = re.search(r"MiB Swap:\s*([0-9.]+) total,\s*([0-9.]+) free", b)
print("== load", m.group(1) if m else "?", "mem total/free", mem.groups() if mem else "?", "swap total/free", swp.groups() if swp else "?")
top = re.findall(r"\n\s*\d+\s+\S*\s+\d+\s+-?\d+\s+\S+\s+\S+\s+\S+\s+\S\s+([0-9.]+)\s+([0-9.]+)\s+\S+\s+(\S+)", b)
print("   top", top[:5])
V = "/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys1']"
b, dt = call({"type": "config", "action": "get", "xpath": V + "/tag", "key": key})
print("== candidate tags (%.1fs)" % dt, sq(b, 300))
PY
REMOTE

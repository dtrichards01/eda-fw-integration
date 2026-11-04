#!/bin/bash
# Read-only: capture "show interface all" from the Palo Alto for the probe tests.
# Writes firewall/internal/probe/testdata/pan-interface-all.xml with the key redacted.
set -eu
OUT=/mnt/c/Users/darrenri/Projects/eda-fw-integration/firewall/internal/probe/testdata
mkdir -p "$OUT"
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'python3 -' > "$OUT/pan-interface-all.xml" << 'PY'
import re, ssl, urllib.parse, urllib.request
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
def call(params):
    return urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=120).read().decode("utf-8", "replace")
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
body = call({"type": "op", "cmd": "<show><interface>all</interface></show>", "key": key})
print(body.replace(key, "REDACTED"))
PY
wc -c "$OUT/pan-interface-all.xml"
python3 - "$OUT/pan-interface-all.xml" << 'PY'
import re, sys
t = open(sys.argv[1]).read()
for m in re.finditer(r"<entry>(.*?)</entry>", t, re.S):
    e = m.group(1)
    f = lambda k: (re.search("<%s>([^<]*)</%s>" % (k, k), e) or [None, ""])[1]
    if f("name").startswith("ethernet1/"):
        print({k: f(k) for k in ("name", "zone", "ip", "state", "tag", "vsys", "fwd")})
PY

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- vni --"
$K -n clab-pan-d3l get bridgedomains.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,VNI:.status.vni,EVI:.status.evi,STATE:.status.operationalState
echo "-- ping --"
docker exec clab-pan-d3l-spine1 sr_cli -d "ping 10.23.0.1 network-instance default -c 2"
docker exec clab-pan-d3l-spine2 sr_cli -d "ping 10.24.0.1 network-instance default -c 2"
python3 - << 'PY'
import base64, json, ssl, urllib.parse, urllib.request, subprocess, http.cookiejar
raw = subprocess.check_output([
    "kubectl","--context","admin@eda-compute-cluster","-n","clab-pan-d3l",
    "get","secret","fortigate-admin","-o","json"])
sec = json.loads(raw)
user = base64.b64decode(sec["data"]["username"]).decode()
password = base64.b64decode(sec["data"]["password"]).decode()
ctx = ssl._create_unverified_context()

def session(port):
    cj = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(
        urllib.request.HTTPSHandler(context=ctx),
        urllib.request.HTTPCookieProcessor(cj))
    body = ("username=%s&secretkey=%s&ajax=1" % (
        urllib.parse.quote(user), urllib.parse.quote(password))).encode()
    req = urllib.request.Request("https://100.124.186.50:%s/logincheck" % port, data=body)
    req.add_header("Content-Type", "application/x-www-form-urlencoded")
    opener.open(req, timeout=20).read()
    token = ""
    for c in cj:
        if c.name.startswith("ccsrftoken"):
            token = c.value.strip('"')
    return opener, token

def get(opener, token, port, path):
    r = urllib.request.Request("https://100.124.186.50:%s%s" % (port, path))
    r.add_header("X-CSRFTOKEN", token)
    with opener.open(r, timeout=30) as resp:
        return json.loads(resp.read().decode())

op, tok = session(8443)
bgp = get(op, tok, 8443, "/api/v2/cmdb/router/bgp")
results = bgp.get("results")
row = results[0] if isinstance(results, list) and results else results if isinstance(results, dict) else {}
print("fg1-as", row.get("as"), "rid", row.get("router-id"), "top-keys", sorted(row)[:30])
neighbors = row.get("neighbor") or []
if isinstance(neighbors, dict):
    print("fg1-neighbor-type", sorted(neighbors)[:15])
    neighbors = neighbors.get("neighbor") or []
print("fg1-neighbor-count", len(neighbors) if isinstance(neighbors, list) else type(neighbors).__name__)
if isinstance(neighbors, list) and neighbors and isinstance(neighbors[0], dict):
    print("fg1-neighbor-keys", sorted(neighbors[0]))
    for n in neighbors:
        print("fg1-neighbor", n.get("ip"), "remote-as", n.get("remote-as"), "interface", n.get("interface"), "update-source", n.get("update-source"))

op2, tok2 = session(8445)
bgp2 = get(op2, tok2, 8445, "/api/v2/cmdb/router/bgp")
results = bgp2.get("results")
row = results[0] if isinstance(results, list) and results else results if isinstance(results, dict) else {}
print("fg2-as", row.get("as"), "rid", row.get("router-id"))
print("fg2-top-keys", sorted(row)[:40])
neighbors = row.get("neighbor")
print("fg2-neighbor-type", type(neighbors).__name__)
if isinstance(neighbors, dict):
    print("fg2-neighbor-keys", sorted(neighbors)[:20])
elif isinstance(neighbors, list) and neighbors and isinstance(neighbors[0], dict):
    print("fg2-neighbor-item-keys", sorted(neighbors[0]))
# schema hint
schema = bgp2.get("schema") or bgp.get("schema")
print("schema-present", bool(schema))
PY
REMOTE

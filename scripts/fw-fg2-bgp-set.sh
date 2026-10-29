#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
python3 - << 'PY'
import base64, json, ssl, urllib.parse, urllib.request, subprocess, http.cookiejar
raw = subprocess.check_output([
    "kubectl","--context","admin@eda-compute-cluster","-n","clab-pan-d3l",
    "get","secret","fortigate-admin","-o","json"])
sec = json.loads(raw)
user = base64.b64decode(sec["data"]["username"]).decode()
password = base64.b64decode(sec["data"]["password"]).decode()
ctx = ssl._create_unverified_context()
cj = http.cookiejar.CookieJar()
opener = urllib.request.build_opener(
    urllib.request.HTTPSHandler(context=ctx),
    urllib.request.HTTPCookieProcessor(cj))
body = ("username=%s&secretkey=%s&ajax=1" % (
    urllib.parse.quote(user), urllib.parse.quote(password))).encode()
req = urllib.request.Request("https://100.124.186.50:8445/logincheck", data=body)
req.add_header("Content-Type", "application/x-www-form-urlencoded")
opener.open(req, timeout=20).read()
token = ""
for c in cj:
    if c.name.startswith("ccsrftoken"):
        token = c.value.strip('"')
if not token:
    raise SystemExit("no csrf")

def call(method, path, payload=None):
    data = None if payload is None else json.dumps(payload).encode()
    r = urllib.request.Request("https://100.124.186.50:8445" + path, data=data, method=method)
    r.add_header("X-CSRFTOKEN", token)
    if payload is not None:
        r.add_header("Content-Type", "application/json")
    try:
        with opener.open(r, timeout=40) as resp:
            raw = resp.read().decode()
            code = resp.status
    except urllib.error.HTTPError as exc:
        raw = exc.read().decode()
        code = exc.code
    try:
        parsed = json.loads(raw) if raw else {}
    except Exception:
        parsed = {"raw": raw[:300]}
    status = parsed.get("status")
    err = parsed.get("http_status") or parsed.get("error")
    cli = parsed.get("cli_error")
    print(method, path, "http", code, "status", status, "err", err, "cli", (str(cli)[:240] if cli else ""))
    return code, parsed

import urllib.error
bgp = call("GET", "/api/v2/cmdb/router/bgp")[1]
results = bgp.get("results")
row = results[0] if isinstance(results, list) and results else results if isinstance(results, dict) else {}
print("before-as", row.get("as"), "rid", row.get("router-id"), "neighbors", len(row.get("neighbor") or []))
code, put = call("PUT", "/api/v2/cmdb/router/bgp", {"as": 65202, "router-id": "10.23.0.1"})
if code >= 300 or (isinstance(put, dict) and put.get("status") not in (None, "success")):
    raise SystemExit("as put failed")
for neighbor in (
    {"ip": "10.23.0.254", "remote-as": 102, "interface": "port2", "activate": "enable", "activate-evpn": "enable"},
    {"ip": "10.24.0.254", "remote-as": 102, "interface": "port3", "activate": "enable", "activate-evpn": "enable"},
):
    call("POST", "/api/v2/cmdb/router/bgp/neighbor", neighbor)
bgp = call("GET", "/api/v2/cmdb/router/bgp")[1]
results = bgp.get("results")
row = results[0] if isinstance(results, list) and results else results if isinstance(results, dict) else {}
print("after-as", row.get("as"), "rid", row.get("router-id"))
for n in row.get("neighbor") or []:
    if isinstance(n, dict):
        print("neighbor", n.get("ip"), "remote-as", n.get("remote-as"), "interface", n.get("interface"), "evpn", n.get("activate-evpn"), "activate", n.get("activate"))
PY
echo "-- wait --"
sleep 8
echo "-- spine peers --"
docker exec clab-pan-d3l-spine1 sr_cli -d "show network-instance default protocols bgp neighbor" | awk 'NR==1 || /10\.23\.0\.1|10\.24\.0\.1|State|Peer/'
docker exec clab-pan-d3l-spine2 sr_cli -d "show network-instance default protocols bgp neighbor" | awk 'NR==1 || /10\.24\.0\.1|State/'
K="kubectl --context admin@eda-compute-cluster"
$K -n clab-pan-d3l get defaultbgppeers.protocols.eda.nokia.com -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState,SESSION:.status.sessionState,LAST:.status.lastState,PEERAS:.status.peerAS
REMOTE

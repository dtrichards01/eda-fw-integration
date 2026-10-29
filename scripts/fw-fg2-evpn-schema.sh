#!/bin/bash
# Read only. FortiGate 2 VXLAN and EVPN schema, and the fabric side of the two client networks.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- bridge domains --"
$K -n clab-pan-d3l get bridgedomains.services.eda.nokia.com -o json | python3 -c '
import json, sys
for item in json.load(sys.stdin)["items"]:
    print(item["metadata"]["name"], "spec", json.dumps({k: v for k, v in item["spec"].items() if k in ("vni", "evi", "eviPool", "vniPool", "tunnelIndexPool", "type", "exportTarget", "importTarget")}), "status", json.dumps({k: v for k, v in (item.get("status") or {}).items() if k in ("vni", "evi", "exportTarget", "importTarget", "operationalState")}))
'
echo "-- virtual networks --"
$K -n clab-pan-d3l get virtualnetworks.v2.services.eda.nokia.com -o custom-columns=NAME:.metadata.name --no-headers || true
echo "-- firewall interfaces --"
$K -n clab-pan-d3l get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,NIC:.spec.name --no-headers || true
echo "-- firewalls --"
$K -n clab-pan-d3l get firewalls.firewall.eda.labs -o json | python3 -c '
import json, sys
for item in json.load(sys.stdin)["items"]:
    spec = item["spec"]
    print(item["metadata"]["name"], spec.get("vendor"), "peering" in spec, spec.get("management", {}).get("url"))
'
python3 - << 'PY'
import base64, json, ssl, urllib.parse, urllib.request, subprocess, http.cookiejar
raw = subprocess.check_output([
    "kubectl", "--context", "admin@eda-compute-cluster", "-n", "clab-pan-d3l",
    "get", "secret", "fortigate-admin", "-o", "json"])
sec = json.loads(raw)
user = base64.b64decode(sec["data"]["username"]).decode()
password = base64.b64decode(sec["data"]["password"]).decode()
ctx = ssl._create_unverified_context()
cj = http.cookiejar.CookieJar()
opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx), urllib.request.HTTPCookieProcessor(cj))
body = ("username=%s&secretkey=%s&ajax=1" % (urllib.parse.quote(user), urllib.parse.quote(password))).encode()
req = urllib.request.Request("https://100.124.186.50:8445/logincheck", data=body)
req.add_header("Content-Type", "application/x-www-form-urlencoded")
opener.open(req, timeout=20).read()
token = ""
for c in cj:
    if c.name.startswith("ccsrftoken"):
        token = c.value.strip('"')

def get(path):
    r = urllib.request.Request("https://100.124.186.50:8445" + path)
    r.add_header("X-CSRFTOKEN", token)
    try:
        with opener.open(r, timeout=30) as resp:
            return json.loads(resp.read().decode())
    except Exception as exc:
        return {"error": str(exc)}

status = get("/api/v2/monitor/system/status?vdom=root")
print("version", status.get("version"), "build", status.get("build"))
for path in ("/api/v2/cmdb/system/vxlan?vdom=root&action=schema",
             "/api/v2/cmdb/system/evpn?vdom=root&action=schema",
             "/api/v2/cmdb/system/zone?vdom=root&action=schema"):
    body = get(path)
    if "error" in body:
        print(path, "error", body["error"])
        continue
    results = body.get("results") or {}
    children = results.get("children") or {}
    print(path)
    for name, child in children.items():
        line = name + " " + str(child.get("type"))
        if child.get("options"):
            line += " " + ",".join(o.get("name", "") for o in child["options"][:8])
        if child.get("children"):
            line += " children=" + ",".join(child["children"].keys())
        print("  ", line)
for path in ("/api/v2/cmdb/system/vxlan?vdom=root", "/api/v2/cmdb/system/evpn?vdom=root", "/api/v2/cmdb/system/zone?vdom=root"):
    body = get(path)
    print(path, json.dumps(body.get("results", body.get("error")))[:600])
bgp = get("/api/v2/cmdb/router/bgp?vdom=root")
row = bgp.get("results") or {}
if isinstance(row, list):
    row = row[0] if row else {}
for n in row.get("neighbor") or []:
    print("neighbor", n.get("ip"), n.get("remote-as"), n.get("interface"), "evpn", n.get("activate-evpn"), "ipv4", n.get("activate"))
print("bgp keys with evpn", [k for k in row if "evpn" in k or "l2vpn" in k])
mon = get("/api/v2/monitor/router/bgp/neighbors?vdom=root")
for n in mon.get("results") or []:
    print("session", n.get("neighbor_ip"), n.get("remote_as"), n.get("state"))
PY
REMOTE

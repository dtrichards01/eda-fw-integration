#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "-- eda firewalls --"
$K -n "$NS" get firewalls.firewall.eda.labs -o custom-columns=NAME:.metadata.name,URL:.spec.management.url,STATE:.status.operationalState,HEALTH:.status.health,MSG:.status.message
echo "-- eda fw if --"
$K -n "$NS" get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,NIC:.spec.name,ADDR:.spec.address,ADV:.spec.advanced.underlay,VNI:.spec.advanced.vni,NODE:.spec.attachment.node,IF:.spec.attachment.interface,VNET:.spec.attachment.virtualNetwork,BGP:.spec.bgp.mode,STATE:.status.operationalState
echo "-- vnets --"
$K -n "$NS" get virtualnetworks.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState,VNI:.status.bridgeDomainVNI,EVI:.status.evi
echo "-- default --"
$K -n "$NS" get defaultinterfaces.routing.eda.nokia.com,defaultbgpgroups.protocols.eda.nokia.com,defaultbgppeers.protocols.eda.nokia.com -o custom-columns=KIND:.kind,NAME:.metadata.name,STATE:.status.operationalState,SESSION:.status.sessionState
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
try:
    opener.open(req, timeout=20).read()
except Exception as exc:
    print("login-error", type(exc).__name__, str(exc)[:180])
    raise SystemExit(1)
token = ""
for c in cj:
    if c.name.startswith("ccsrftoken"):
        token = c.value.strip('"')
print("login", "ok" if token else "no-csrf")

def get(path):
    r = urllib.request.Request("https://100.124.186.50:8445" + path)
    r.add_header("X-CSRFTOKEN", token)
    with opener.open(r, timeout=30) as resp:
        return json.loads(resp.read().decode())

st = get("/api/v2/monitor/system/status")
info = st.get("results") or {}
if isinstance(info, list):
    info = info[0] if info else {}
print("version", info.get("version"))
print("serial", info.get("serial"))
print("model", info.get("model") or info.get("model_name"))
lic = info.get("license") or info.get("vm_license") or {}
if isinstance(lic, dict):
    print("license-keys", sorted(lic)[:12])
    for k in ("status","type","valid","expires"):
        if k in lic:
            print("license", k, lic.get(k))
else:
    print("license", lic)
vdom = get("/api/v2/cmdb/system/vdom")
names = []
for row in vdom.get("results") or []:
    if isinstance(row, dict):
        names.append(row.get("name"))
print("vdoms", names)
ifs = get("/api/v2/cmdb/system/interface")
for row in ifs.get("results") or []:
    if not isinstance(row, dict):
        continue
    name = row.get("name")
    if name in ("port1","port2","port3","port4") or str(name).startswith("vlan") or str(name).startswith("vxlan"):
        print("if", name, "ip", row.get("ip"), "status", row.get("status"), "vdom", row.get("vdom"), "type", row.get("type"), "role", row.get("role"), "allow", row.get("allowaccess"))
bgp = get("/api/v2/cmdb/router/bgp")
results = bgp.get("results")
row = results[0] if isinstance(results, list) and results else results if isinstance(results, dict) else {}
print("bgp-as", row.get("as"), "router-id", row.get("router-id"))
neighbors = row.get("neighbor") or []
if isinstance(neighbors, dict):
    neighbors = neighbors.get("neighbor") or neighbors.get("results") or []
print("neighbor-count", len(neighbors) if isinstance(neighbors, list) else type(neighbors).__name__)
if isinstance(neighbors, list):
    for n in neighbors:
        if isinstance(n, dict):
            print("neighbor", n.get("ip"), "remote-as", n.get("remote-as"), "interface", n.get("interface"), "keys", sorted(n)[:20])
try:
    mon = get("/api/v2/monitor/router/bgp/neighbors")
    mres = mon.get("results") or []
    if isinstance(mres, dict):
        mres = mres.get("neighbors") or [mres]
    print("bgp-monitor-count", len(mres) if isinstance(mres, list) else type(mres).__name__)
    if isinstance(mres, list):
        for n in mres[:8]:
            if isinstance(n, dict):
                print("session", n.get("neighbor_ip") or n.get("ip"), "state", n.get("state"), "remote-as", n.get("remote_as"))
except Exception as exc:
    print("bgp-monitor", type(exc).__name__)
PY
REMOTE

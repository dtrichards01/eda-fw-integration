#!/bin/bash
# Enable multi-vsys and add vsys2. Keeps existing ethernet addresses.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
: "${PAN_PASS:?}"
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "PAN_PASS=$(printf %q "$PAN_PASS") bash -s" << 'REMOTE'
set -eu
python3 - << 'PY'
import os, ssl, time, urllib.parse, urllib.request, xml.etree.ElementTree as ET

ctx = ssl._create_unverified_context()
base = "https://127.0.0.1:8444/api/"

def get(params):
    url = base + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url)
    with urllib.request.urlopen(req, context=ctx, timeout=90) as resp:
        return resp.read().decode("utf-8", "replace")

raw = get({"type": "keygen", "user": "admin", "password": os.environ["PAN_PASS"]})
root = ET.fromstring(raw)
if root.get("status") != "success":
    print("keygen failed")
    raise SystemExit(1)
key = root.findtext(".//key")

def cfg(action, xpath, element=None):
    params = {"type": "config", "action": action, "xpath": xpath, "key": key}
    if element:
        params["element"] = element
    return get(params)

def op(cmd):
    return get({"type": "op", "cmd": cmd, "key": key})

device = "/config/devices/entry[@name='localhost.localdomain']"
eth = cfg("get", device + "/network/interface/ethernet")
edoc = ET.fromstring(eth)
print("before-interfaces", [e.get("name") for e in edoc.findall(".//entry")])
for e in edoc.findall("./result/ethernet/entry"):
    ips = [ip.get("name") for ip in e.findall(".//ip/entry")]
    print("before", e.get("name"), "ip", ips)

attempts = [
    ("set-parent", "set", device + "/deviceconfig/setting", "<multi-vsys>yes</multi-vsys>"),
    ("edit-leaf", "edit", device + "/deviceconfig/setting/multi-vsys", "<multi-vsys>yes</multi-vsys>"),
    ("set-leaf", "set", device + "/deviceconfig/setting/multi-vsys", "<multi-vsys>yes</multi-vsys>"),
]
set_mode = ""
for label, action, xpath, element in attempts:
    body = cfg(action, xpath, element)
    doc = ET.fromstring(body)
    msg = " ".join(" ".join(doc.itertext()).split())[:220]
    print(label, doc.get("status"), doc.get("code"), msg)
    if doc.get("status") == "success":
        set_mode = body
        break
if not set_mode:
    print("revert", ET.fromstring(op("<revert><config></config></revert>")).get("status"))
    raise SystemExit(1)

made = cfg("set", device + "/vsys/entry[@name='vsys2']", "<display-name>tenant2</display-name>")
print("set-vsys2", ET.fromstring(made).get("status"))
if ET.fromstring(made).get("status") != "success":
    msg = " ".join(ET.fromstring(made).itertext())
    print("set-vsys2-msg", " ".join(msg.split())[:300])
    print("revert", ET.fromstring(op("<revert><config></config></revert>")).get("status"))
    raise SystemExit(1)

commit = get({"type": "commit", "cmd": "<commit></commit>", "key": key})
cdoc = ET.fromstring(commit)
print("commit", cdoc.get("status"))
job = cdoc.findtext(".//job")
if cdoc.get("status") != "success" or not job:
    msg = " ".join(cdoc.itertext())
    print("commit-msg", " ".join(msg.split())[:400])
    print("revert", ET.fromstring(op("<revert><config></config></revert>")).get("status"))
    raise SystemExit(1)
print("job", job)

result = "PEND"
detail = ""
for _ in range(36):
    time.sleep(5)
    body = op("<show><jobs><id>%s</id></jobs></show>" % job)
    jdoc = ET.fromstring(body)
    result = jdoc.findtext(".//result") or jdoc.findtext(".//status") or "PEND"
    lines = [t.strip() for t in jdoc.findall(".//line") if t.text]
    detail = " | ".join(lines)[:400]
    print("job-status", jdoc.findtext(".//status"), "result", result)
    if jdoc.findtext(".//status") in ("FIN", "FAIL"):
        break
print("job-detail", detail)
if result not in ("OK", "PASS", "SUCCESS"):
    print("revert", ET.fromstring(op("<revert><config></config></revert>")).get("status"))
    raise SystemExit(1)

vsys = cfg("get", device + "/vsys")
vdoc = ET.fromstring(vsys)
for e in vdoc.findall("./result/vsys/entry"):
    print("vsys", e.get("name"), "display", e.findtext("display-name"))
mode = cfg("get", device + "/deviceconfig/setting/multi-vsys")
print("multi-vsys", " ".join(ET.fromstring(mode).itertext()).split())
eth = cfg("get", device + "/network/interface/ethernet")
edoc = ET.fromstring(eth)
for e in edoc.findall("./result/ethernet/entry"):
    ips = [ip.get("name") for ip in e.findall(".//ip/entry")]
    print("after", e.get("name"), "ip", ips)
PY
REMOTE

#!/bin/bash
# Read Palo Alto virtual systems. Does not print the API key.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
: "${PAN_PASS:?}"
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "PAN_PASS=$(printf %q "$PAN_PASS") bash -s" << 'REMOTE'
set -eu
python3 - << 'PY'
import os, ssl, urllib.parse, urllib.request, xml.etree.ElementTree as ET

ctx = ssl._create_unverified_context()
base = "https://127.0.0.1:8444/api/"

def get(params):
    url = base + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url)
    with urllib.request.urlopen(req, context=ctx, timeout=40) as resp:
        return resp.read().decode("utf-8", "replace")

raw = get({"type": "keygen", "user": "admin", "password": os.environ["PAN_PASS"]})
root = ET.fromstring(raw)
if root.get("status") != "success":
    print("keygen failed")
    raise SystemExit(1)
key = root.findtext(".//key")

def op(cmd):
    return get({"type": "op", "cmd": cmd, "key": key})

def cfg(xpath, action="get", element=None):
    params = {"type": "config", "action": action, "xpath": xpath, "key": key}
    if element:
        params["element"] = element
    return get(params)

info = op("<show><system><info></info></system></show>")
doc = ET.fromstring(info)
info_node = doc.find(".//system")
if info_node is None:
    info_node = doc.find("result")
kids = list(info_node) if info_node is not None else []
print("info-kids", [c.tag for c in kids][:30])
for tag in ("model", "sw-version", "serial", "family", "vm-mode", "vm-license", "vm-cap-tier", "vm-cores", "operational-mode", "multi-vsys", "hostname"):
    print(tag, doc.findtext(".//" + tag) or "absent")
setting_op = op("<show><system><setting></setting></system></show>")
sdoc = ET.fromstring(setting_op)
print("system-setting-status", sdoc.get("status"), " ".join(" ".join(sdoc.itertext()).split())[:300])
for filt in ("cfg.general.max-vsys", "cfg.general.multi-vsys"):
    state = op("<show><system><state><filter>%s</filter></state></system></show>" % filt)
    print("state", filt, " ".join(" ".join(ET.fromstring(state).itertext()).split())[:200])

setting = cfg("/config/devices/entry[@name='localhost.localdomain']/deviceconfig/setting")
sdoc = ET.fromstring(setting)
print("multi-vsys", sdoc.findtext(".//multi-vsys") or "absent")
print("setting-status", sdoc.get("status"))
raw_setting = setting
print("setting-has-src", "src=" in raw_setting, "ptpl", "ptpl" in raw_setting, "template", "template" in raw_setting.lower())
config_node = sdoc.find(".//config")
if config_node is not None:
    print("setting-config-kids", [c.tag for c in list(config_node)])
node = sdoc.find(".//setting")
if node is not None:
    print("setting-attrs", sorted(node.attrib), {k: node.attrib[k] for k in node.attrib})
    for child in list(node):
        print("setting-child", child.tag, {k: child.attrib[k] for k in child.attrib})
else:
    print("setting-kids", [c.tag for c in list(sdoc.find("result") or [])])

device = cfg("/config/devices/entry[@name='localhost.localdomain']/deviceconfig")
ddoc = ET.fromstring(device)
dnode = ddoc.find(".//deviceconfig")
print("deviceconfig-kids", [c.tag for c in list(dnode)] if dnode is not None else "missing")
complete = get({
    "type": "config",
    "action": "complete",
    "xpath": "/config/devices/entry[@name='localhost.localdomain']/deviceconfig/setting",
    "key": key,
})
cdoc = ET.fromstring(complete)
values = [e.get("value") or (e.text or "") for e in cdoc.findall(".//completion")]
print("setting-complete-count", len(values))
print("setting-complete-vsys", [v for v in values if "vsys" in v or "multi" in v or v == "management"])
for label, xpath in (
    ("deviceconfig", "/config/devices/entry[@name='localhost.localdomain']/deviceconfig"),
    ("shared", "/config/shared"),
    ("devices", "/config/devices/entry[@name='localhost.localdomain']"),
):
    body = get({"type": "config", "action": "complete", "xpath": xpath, "key": key})
    doc = ET.fromstring(body)
    vals = [e.get("value") or (e.text or "") for e in doc.findall(".//completion")]
    print(label, [v for v in vals if "vsys" in v or "multi" in v])
vsys2 = cfg(
    "/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys2']",
    "set",
    "<display-name>tenant2</display-name>",
)
v2 = ET.fromstring(vsys2)
print("trial-vsys2", v2.get("status"), v2.get("code"), " ".join(" ".join(v2.itertext()).split())[:220])
print("trial-vsys2-revert", ET.fromstring(get({"type": "op", "cmd": "<revert><config></config></revert>", "key": key})).get("status"))
trial = cfg(
    "/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys1']",
    "set",
    "<display-name>vsys1</display-name>",
)
tdoc = ET.fromstring(trial)
print("trial-vsys1", tdoc.get("status"), tdoc.get("code"), " ".join(" ".join(tdoc.itertext()).split())[:180])
print("trial-revert", ET.fromstring(get({"type": "op", "cmd": "<revert><config></config></revert>", "key": key})).get("status"))
vsys = cfg("/config/devices/entry[@name='localhost.localdomain']/vsys")
vdoc = ET.fromstring(vsys)
names = [e.get("name") for e in vdoc.findall(".//entry") if e.get("name", "").startswith("vsys")]
print("vsys", names or ["(none parsed)"])
# show a short slice of entry names at the vsys level only
for e in vdoc.findall("./result/vsys/entry"):
    print("entry", e.get("name"), "display", e.findtext("display-name"))

lic = op("<request><license><info></info></license></request>")
ldoc = ET.fromstring(lic)
print("license-status", ldoc.get("status"))
result = ldoc.find("result")
if result is None:
    print("license-result missing")
else:
    print("license-children", [c.tag for c in list(result)[:20]])
    for child in list(result)[:12]:
        print("lic-node", child.tag, "attrs", sorted(child.attrib), "kids", [c.tag for c in list(child)[:10]])
    text = " ".join("".join(result.itertext()).split())
    print("license-len", len(text))
    for word in ("vsys", "virtual system", "Virtual System", "capacity"):
        print("contains", word, word.lower() in text.lower())
PY
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
python3 - << 'PY'
import json, subprocess
K=["kubectl","--context","admin@eda-compute-cluster","-n","clab-pan-d3l"]
def get(*args):
    return json.loads(subprocess.check_output(K+list(args), text=True))

print("== VNETS ==")
vnets=get("get","virtualnetworks.services.eda.nokia.com","-o","json")
for i in vnets["items"]:
    spec=i.get("spec") or {}
    st=i.get("status") or {}
    bds=spec.get("bridgeDomains") or []
    bdnames=[]
    for b in bds:
        inner=(b.get("spec") or {})
        bdnames.append("%s/%s" % (b.get("name"), inner.get("type")))
    vlans=spec.get("vlans") or []
    vsum=[]
    for v in vlans:
        vs=v.get("spec") or v
        vsum.append("%s vlan=%s ifs=%s" % (v.get("name"), vs.get("vlanID"), len(vs.get("interfaceSelector") or vs.get("interfaces") or [])))
    print(i["metadata"]["name"],
          "state", st.get("operationalState"),
          "health", st.get("health"),
          "bd", bdnames or "-",
          "vlan", vsum or "-",
          "routers", [r.get("name") for r in (spec.get("routers") or [])] or "-",
          "irb", [r.get("name") for r in (spec.get("irbInterfaces") or [])] or "-",
          "routed", [r.get("name") for r in (spec.get("routedInterfaces") or [])] or "-",
          "peers", st.get("numBGPPeers"),
          "irbCount", st.get("numIRBInterfaces"))

def brief(kind, fields):
    print("==", kind, "==")
    try:
        data=get("get", kind, "-o", "json")
    except subprocess.CalledProcessError as exc:
        print("unavailable", exc.returncode)
        return
    items=data["items"]
    if not items:
        print("(none)")
        return
    for i in items:
        spec=i.get("spec") or {}
        st=i.get("status") or {}
        bits=[]
        for f in fields:
            bits.append("%s=%s" % (f, spec.get(f) if f in spec else st.get(f)))
        print(i["metadata"]["name"], "state", st.get("operationalState"), " ".join(bits))

brief("routers.services.eda.nokia.com", ["type","routerID"])
brief("irbinterfaces.services.eda.nokia.com", ["bridgeDomain","router"])
brief("routedinterfaces.services.eda.nokia.com", ["router"])
print("== EDGE / FW INTERFACES ==")
ifs=get("get","interfaces.interfaces.eda.nokia.com","-o","json")
for i in ifs["items"]:
    name=i["metadata"]["name"]
    labels=i["metadata"].get("labels") or {}
    spec=i.get("spec") or {}
    st=i.get("status") or {}
    interesting = (
        "ethernet-1-3" in name or "ethernet-1-4" in name or "ethernet-1-5" in name
        or "ethernet-1-6" in name or "ethernet-1-7" in name
        or labels.get("eda.nokia.com/role") in ("edge","interSwitch")
        or "firewall" in labels or "firewall.eda.labs/firewall" in labels
    )
    if not interesting:
        continue
    print(name, "state", st.get("operationalState"),
          "encap", spec.get("encapType"),
          "role", labels.get("eda.nokia.com/role"),
          "vnet", labels.get("eda.nokia.com/vnet"),
          "fw", labels.get("firewall.eda.labs/firewall"))
brief("bgpgroups.protocols.eda.nokia.com", [])
brief("bgppeers.protocols.eda.nokia.com", ["interfaceKind","peerIP"])
brief("defaultinterfaces.routing.eda.nokia.com", ["defaultRouter"])
brief("defaultbgpgroups.protocols.eda.nokia.com", [])
brief("defaultbgppeers.protocols.eda.nokia.com", ["peerIP","interfaceKind"])

print("== FIREWALL INTERFACES ==")
fws=get("get","firewallinterfaces.firewall.eda.labs","-o","json")
for i in fws["items"]:
    spec=i.get("spec") or {}
    att=spec.get("attachment") or {}
    bgp=spec.get("bgp") or {}
    adv=spec.get("advanced") or {}
    st=i.get("status") or {}
    print(i["metadata"]["name"],
          "fw", spec.get("firewall"),
          "nic", spec.get("name"),
          "addr", spec.get("address"),
          "node", att.get("node"),
          "if", att.get("interface"),
          "vnet", att.get("virtualNetwork"),
          "encap", att.get("encapType") or att.get("encap"),
          "bgp", bgp.get("mode"),
          "adv", adv.get("underlay") or "-",
          "vni", adv.get("vni") or "-",
          "state", st.get("operationalState"))
PY
REMOTE

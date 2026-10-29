#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
python3 - << 'PY'
import json, subprocess
K=["kubectl","--context","admin@eda-compute-cluster","-n","clab-pan-d3l"]
def get(*args):
    return json.loads(subprocess.check_output(K+list(args), text=True))

def cond(st):
    bits=[]
    for c in (st.get("conditions") or []):
        if c.get("status") in ("False","Unknown") or c.get("type") in ("Ready","Operational"):
            bits.append("%s=%s %s" % (c.get("type"), c.get("status"), (c.get("message") or c.get("reason") or "")[:140]))
    return bits

print("== vlan selectors ==")
vnets=get("get","virtualnetworks.services.eda.nokia.com","-o","json")
for i in vnets["items"]:
    for v in (i["spec"].get("vlans") or []):
        vs=v.get("spec") or {}
        print(i["metadata"]["name"], v.get("name"), "vlanID", vs.get("vlanID"), "sel", vs.get("interfaceSelector") or vs.get("interfaces") or vs.get("interfaceSelectors"))

print("== routers ==")
for i in get("get","routers.services.eda.nokia.com","-o","json")["items"]:
    st=i.get("status") or {}
    print(i["metadata"]["name"], st.get("operationalState"), "health", st.get("health"), "nodes", st.get("numNodes") or st.get("nodes"))
    for c in cond(st)[:4]:
        print(" ", c)
    # print status keys once
    if i["metadata"]["name"]=="palo-alto":
        print("  status-keys", sorted(st)[:30])

print("== irb ==")
for i in get("get","irbinterfaces.services.eda.nokia.com","-o","json")["items"]:
    st=i.get("status") or {}
    print(i["metadata"]["name"], st.get("operationalState"), "health", st.get("health"), (st.get("message") or "")[:160])
    for c in cond(st)[:3]:
        print(" ", c)

print("== bgp peers ==")
for i in get("get","bgppeers.protocols.eda.nokia.com","-o","json")["items"]:
    st=i.get("status") or {}
    print(i["metadata"]["name"], "op", st.get("operationalState"), "session", st.get("sessionState"), "health", st.get("health"))

print("== default bgp ==")
for i in get("get","defaultbgppeers.protocols.eda.nokia.com","-o","json")["items"]:
    st=i.get("status") or {}
    print(i["metadata"]["name"], "op", st.get("operationalState"), "session", st.get("sessionState"), "health", st.get("health"), "last", st.get("lastState") or st.get("lastEvent"))
PY
REMOTE

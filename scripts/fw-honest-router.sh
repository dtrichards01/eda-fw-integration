#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
python3 - << 'PY'
import json, subprocess
K=["kubectl","--context","admin@eda-compute-cluster","-n","clab-pan-d3l"]
def get(name):
    return json.loads(subprocess.check_output(K+["get","router.services.eda.nokia.com",name,"-o","json"], text=True))
for name in ("palo-alto","fortigate"):
    st=get(name).get("status") or {}
    print("==", name, st.get("operationalState"), "nodes", st.get("numNodes"))
    for key in ("irbInterfaces","routedInterfaces","bgpPeers","nodes"):
        val=st.get(key)
        text=json.dumps(val, default=str)
        print(key, text[:700])
PY
REMOTE

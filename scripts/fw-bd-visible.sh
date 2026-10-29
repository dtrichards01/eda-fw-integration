#!/bin/bash
# Read only. Are bridge domains built inside a virtual network visible to kubectl?
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- virtual networks with bridge domains --"
$K get virtualnetworks.v2.services.eda.nokia.com -A -o json < /dev/null | python3 -c '
import json, sys
for item in json.load(sys.stdin)["items"]:
    bds = [bd["name"] for bd in item["spec"].get("bridgeDomains") or []]
    if bds:
        print(item["metadata"]["namespace"], item["metadata"]["name"], bds)
' | head -8
echo "-- bridge domains --"
$K get bridgedomains.v2.services.eda.nokia.com -A -o json < /dev/null | python3 -c '
import json, sys
for item in json.load(sys.stdin)["items"]:
    meta = item["metadata"]
    owners = [o.get("kind") + "/" + o.get("name") for o in meta.get("ownerReferences") or []]
    labels = {k: v for k, v in (meta.get("labels") or {}).items() if "eda" in k}
    st = item.get("status") or {}
    print(meta["namespace"], meta["name"], "vni", st.get("vni"), "evi", st.get("evi"), "export", st.get("exportTarget"), "import", st.get("importTarget"), "owners", owners, labels)
' | head -12
REMOTE

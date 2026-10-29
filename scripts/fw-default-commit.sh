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
K = ["kubectl", "--context", "admin@eda-compute-cluster", "-n", "clab-pan-d3l"]

def get(kind, name):
    return json.loads(subprocess.check_output(K + ["get", kind, name, "-o", "json"]))

for name in ("pan-inside", "pan-outside", "fg-inside", "fg-outside"):
    obj = get("virtualnetwork.services.eda.nokia.com", name)
    raw = (obj["metadata"].get("annotations") or {}).get("core.eda.nokia.com/running-version") or ""
    committed = json.loads(raw)
    obj["spec"] = committed["spec"]
    subprocess.run(K + ["replace", "-f", "-"], input=json.dumps(obj).encode(), check=True)
    print("restored", name)

for kind, name in (
    ("defaultrouter.routing.eda.nokia.com", "spine1"),
    ("defaultrouter.routing.eda.nokia.com", "spine2"),
    ("defaultinterface.routing.eda.nokia.com", "spine1-fortigate-2"),
    ("defaultinterface.routing.eda.nokia.com", "spine2-fortigate-2"),
    ("defaultbgpgroup.protocols.eda.nokia.com", "fortigate-2-underlay"),
    ("defaultbgppeer.protocols.eda.nokia.com", "spine1-fortigate-2"),
    ("defaultbgppeer.protocols.eda.nokia.com", "spine2-fortigate-2"),
):
    subprocess.check_call(K + ["annotate", kind, name, "reconcile-trigger=show", "--overwrite"])
    print("touched", name)
PY
sleep 10
kubectl --context admin@eda-compute-cluster -n clab-pan-d3l get defaultinterfaces.routing.eda.nokia.com,defaultbgppeers.protocols.eda.nokia.com,defaultbgpgroups.protocols.eda.nokia.com,defaultrouters.routing.eda.nokia.com
echo "-- latest --"
kubectl --context admin@eda-compute-cluster -n eda-system get transactionresults.core.eda.nokia.com --sort-by=.metadata.creationTimestamp | tail -n 4
REMOTE

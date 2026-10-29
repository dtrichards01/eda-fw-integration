#!/bin/bash
# Move Fortinet-1 and Palo Alto BGP onto their VNETs, and Fortinet-2 onto spine default eBGP.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
SSH=(ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51)
KCTX="kubectl --context admin@eda-compute-cluster"

apply() {
  "${SSH[@]}" "$KCTX apply -f -" < "$1"
}

apply "$ROOT/pan-d3l-vnets.yaml"
apply "$ROOT/pan-d3l-fw.yaml"

"${SSH[@]}" 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
python3 - << 'PY'
import json, subprocess
K = ["kubectl", "--context", "admin@eda-compute-cluster", "-n", "clab-pan-d3l"]

def get(kind, name):
    raw = subprocess.check_output(K + ["get", kind, name, "-o", "json"])
    return json.loads(raw)

def patch(kind, name, ops):
    if not ops:
        print("skip", kind, name)
        return
    subprocess.check_call(K + ["patch", kind, name, "--type=json", "-p", json.dumps(ops)])
    print("patched", kind, name, len(ops))

def drop(spec, path):
    cur = spec
    for key in path[:-1]:
        if not isinstance(cur, dict) or key not in cur:
            return None
        cur = cur[key]
    if isinstance(cur, dict) and path[-1] in cur:
        return {"op": "remove", "path": "/" + "/".join(path)}
    return None

for fw in ("fortigate", "fortigate-2", "palo-alto"):
    spec = get("firewall.firewall.eda.labs", fw)["spec"]
    patch("firewall.firewall.eda.labs", fw, [op for op in [drop(spec, ["peering"])] if op])

drops = {
    "fortigate-inside": [["bgp"]],
    "fortigate-outside": [["bgp"]],
    "palo-alto-inside": [["bgp"]],
    "palo-alto-outside": [["bgp"]],
    "fortigate-2-local": [["bgp"], ["advanced"], ["attachment"]],
    "fortigate-2-remote": [["bgp"], ["advanced"], ["attachment"]],
}
for name, paths in drops.items():
    spec = get("firewallinterface.firewall.eda.labs", name)["spec"]
    patch("firewallinterface.firewall.eda.labs", name, [op for op in (drop(spec, p) for p in paths) if op])
PY
echo "-- release fg2 service vrf --"
$K delete bgppeers.protocols.eda.nokia.com fortigate-2-fg2-local fortigate-2-fg2-remote --ignore-not-found
$K delete irbinterfaces.services.eda.nokia.com fg2-local-gw fg2-remote-gw --ignore-not-found
$K delete bgpgroups.protocols.eda.nokia.com fortigate-2-ibgp --ignore-not-found
$K delete routers.services.eda.nokia.com fortigate-2 --ignore-not-found
for n in spine1-ethernet-1-3 spine2-ethernet-1-3; do
  $K label "interface.interfaces.eda.nokia.com/$n" eda.nokia.com/role- eda.nokia.com/vnet- firewall.eda.labs/firewall- app.kubernetes.io/managed-by- --overwrite || true
done
REMOTE

apply "$ROOT/pan-d3l-fg2.yaml"
echo "-- wait for the spine ports to leave the client VNET --"
sleep 8
apply "$ROOT/pan-d3l-fg2-underlay.yaml"

echo "-- wait --"
sleep 12

"${SSH[@]}" 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
echo "-- spine as --"
docker exec clab-pan-d3l-spine1 sr_cli -d "info from state network-instance default protocols bgp autonomous-system"
echo "-- default peers --"
$K get defaultbgppeers.protocols.eda.nokia.com -o custom-columns=NAME:.metadata.name,IP:.spec.peerIP,STATE:.status.sessionState,OP:.status.operationalState,REASON:.status.healthScoreReason
echo "-- default if --"
$K get defaultinterfaces.routing.eda.nokia.com -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState,REASON:.status.healthScoreReason
echo "-- vnets --"
$K get virtualnetworks.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState,PEERS:.status.numBGPPeers,IRB:.status.numIRBInterfaces,FAIL:.metadata.annotations.core\\.eda\\.nokia\\.com/failed-transaction
echo "-- service bgp --"
$K get bgppeers.protocols.eda.nokia.com -o custom-columns=NAME:.metadata.name,STATE:.status.sessionState,OP:.status.operationalState
echo "-- bridges --"
$K get bridgedomains.services.eda.nokia.com fg2-local fg2-remote -o custom-columns=NAME:.metadata.name,VNI:.status.vni,EVI:.status.evi,STATE:.status.operationalState
echo "-- latest tx --"
kubectl --context admin@eda-compute-cluster -n eda-system get transactionresults.core.eda.nokia.com --sort-by=.metadata.creationTimestamp | tail -n 6
REMOTE

#!/bin/bash
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
SSH=(ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51)
KCTX="kubectl --context admin@eda-compute-cluster"
"${SSH[@]}" 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K delete bgppeers.protocols.eda.nokia.com fortigate-2-fg2-local fortigate-2-fg2-remote --ignore-not-found
$K delete irbinterfaces.services.eda.nokia.com fg2-local-gw fg2-remote-gw --ignore-not-found
$K delete bgpgroups.protocols.eda.nokia.com fortigate-2-ibgp --ignore-not-found
$K delete routers.services.eda.nokia.com fortigate-2 --ignore-not-found
for n in spine1-ethernet-1-3 spine2-ethernet-1-3; do
  $K label "interface.interfaces.eda.nokia.com/$n" eda.nokia.com/role- eda.nokia.com/vnet- firewall.eda.labs/firewall- app.kubernetes.io/managed-by- || true
done
REMOTE
"${SSH[@]}" "$KCTX apply -f -" < "$ROOT/pan-d3l-fg2.yaml"
"${SSH[@]}" "$KCTX apply -f -" < "$ROOT/pan-d3l-fg2-underlay.yaml"
echo "-- state --"
"${SSH[@]}" 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K get defaultbgppeers.protocols.eda.nokia.com -o custom-columns=NAME:.metadata.name,IP:.spec.peerIP,POL:.spec.exportPolicies,STATE:.status.sessionState
$K get bridgedomains.services.eda.nokia.com fg2-local fg2-remote -o custom-columns=NAME:.metadata.name,VNI:.status.vni,STATE:.status.operationalState
docker exec clab-pan-d3l-spine1 sr_cli -d "info from state network-instance default protocols bgp autonomous-system"
REMOTE

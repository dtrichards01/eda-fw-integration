#!/bin/bash
# Move Fortinet BGP and IRB under the VirtualNetwork so the VNET page shows them.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed -i 's/\r$//' "$ROOT/pan-d3l-vnets.yaml"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$ROOT/pan-d3l-vnets.yaml" nokia@100.124.186.51:/tmp/pan-d3l-vnets.yaml
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K delete bgppeer.protocols.eda.nokia.com \
  fortigate-fg-inside fortigate-fg-outside fortigate-2-fg2-local fortigate-2-fg2-remote \
  --ignore-not-found
$K delete bgpgroup.protocols.eda.nokia.com fortigate-ebgp fortigate-2-ibgp --ignore-not-found
$K delete irbinterface.services.eda.nokia.com \
  fg-inside-gw fg-outside-gw fg2-local-gw fg2-remote-gw \
  --ignore-not-found
$K apply -f /tmp/pan-d3l-vnets.yaml
echo "-- wait for emit --"
sleep 15
echo "-- vnet bgp --"
$K get virtualnetwork.services.eda.nokia.com fg-inside fg-outside fg2-local fg2-remote \
  -o custom-columns=NAME:.metadata.name,PEERS:.spec.protocols.bgp.bgpPeers[*].name,GROUP:.spec.protocols.bgp.bgpGroups[*].name,IRB:.spec.irbInterfaces[*].name
echo "-- children --"
$K get irbinterfaces.services.eda.nokia.com,bgppeers.protocols.eda.nokia.com,bgpgroups.protocols.eda.nokia.com
REMOTE

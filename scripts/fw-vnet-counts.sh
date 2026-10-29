#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- vnets with peers --"
$K get virtualnetworks.services.eda.nokia.com -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,PEERS:.status.numBGPPeers,IRB:.status.numIRBInterfaces,SPECPEERS:.spec.protocols.bgp.bgpPeers[*].name
echo "-- fg-inside protocols --"
$K -n clab-pan-d3l get virtualnetwork.services.eda.nokia.com fg-inside -o jsonpath='{.spec.protocols.bgp.bgpPeers[0].spec.peerIP}{" "}{.spec.protocols.bgp.bgpPeers[0].spec.peerAS.autonomousSystem}{"\n"}'
REMOTE

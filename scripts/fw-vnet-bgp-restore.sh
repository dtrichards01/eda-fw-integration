#!/bin/bash
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed -i 's/\r$//' "$ROOT/pan-d3l-fw-bgp.yaml"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$ROOT/pan-d3l-fw-bgp.yaml" nokia@100.124.186.51:/tmp/pan-d3l-fw-bgp.yaml
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K apply -f /tmp/pan-d3l-fw-bgp.yaml
sleep 8
$K get virtualnetwork.services.eda.nokia.com pan-inside fg-inside fg-outside fg2-local fg2-remote \
  -o custom-columns=NAME:.metadata.name,PEERS:.status.numBGPPeers,DOWN:.status.numBGPPeersOperDown,IRB:.status.numIRBInterfaces
$K get bgppeers.protocols.eda.nokia.com
REMOTE

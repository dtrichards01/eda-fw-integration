#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "==== vnet spec fields ===="
$K explain virtualnetwork.spec | head -n 60
echo "==== irbInterfaces ===="
$K explain virtualnetwork.spec.irbInterfaces || true
echo "==== routers ===="
$K explain virtualnetwork.spec.routers || true
echo "==== live fg-inside irb/routers ===="
$K -n clab-pan-d3l get virtualnetwork.services.eda.nokia.com fg-inside fg2-local pan-inside -o jsonpath='{range .items[*]}{.metadata.name}{" irb="}{.spec.irbInterfaces}{" routers="}{.spec.routers}{"\n"}{end}'
echo
echo "==== irb ===="
$K -n clab-pan-d3l get irbinterfaces.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,BD:.spec.bridgeDomain,ROUTER:.spec.router,NODE:.spec.ipAddresses[0].node,IP:.spec.ipAddresses[0].ipv4Address.ipPrefix,STATE:.status.operationalState
echo "==== peers ===="
$K -n clab-pan-d3l get bgppeers.protocols.eda.nokia.com -o custom-columns=NAME:.metadata.name,GROUP:.spec.group,IF:.spec.interface,NODE:.spec.node,PEER:.spec.peerIP,LAS:.spec.localAS.autonomousSystem,PAS:.spec.peerAS.autonomousSystem,STATE:.status.operationalState
REMOTE

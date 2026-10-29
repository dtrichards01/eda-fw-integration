#!/bin/bash
# Read-only: VirtualNetwork schema for routed interfaces, BGP peers, and router BGP export options.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
for p in spec.routedInterfaces.spec spec.protocols.bgp.bgpPeers.spec spec.protocols.bgp.bgpGroups.spec spec.routers.spec.bgp spec.irbInterfaces.spec; do
  echo "=================== $p"
  $K explain virtualnetworks.services.eda.nokia.com.$p --recursive 2>&1 | sed -n '/^FIELDS:/,$p' | head -80
done
echo "=================== routing policies kinds"
$K api-resources --api-group=routingpolicies.eda.nokia.com -o name | tr '\n' ' '; echo
REMOTE

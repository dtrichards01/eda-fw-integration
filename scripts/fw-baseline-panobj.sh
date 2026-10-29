#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- pan irb --"
$K -n clab-pan-d3l get irbinterface.services.eda.nokia.com pan-inside-gw -o jsonpath='{.spec}' ; echo
echo "-- pan peer --"
$K -n clab-pan-d3l get bgppeer.protocols.eda.nokia.com palo-alto-pan-inside -o jsonpath='{.spec}' ; echo
echo "-- pan group --"
$K -n clab-pan-d3l get bgpgroup.protocols.eda.nokia.com palo-alto-ebgp -o jsonpath='{.spec}' ; echo
echo "-- pools --"
$K -n clab-pan-d3l get indexallocationpools.core.eda.nokia.com -o name
echo "-- explain vnet protocols --"
$K explain virtualnetwork.spec.protocols.bgp.bgpPeers | head -n 25
REMOTE

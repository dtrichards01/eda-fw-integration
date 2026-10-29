#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K explain virtualnetwork.spec.irbInterfaces.spec
echo "==== router spec ===="
$K explain virtualnetwork.spec.routers.spec | head -n 40
echo "==== peer spec required ===="
$K explain virtualnetwork.spec.protocols.bgp.bgpPeers.spec | awk '/required|interface|group|node|peerIP|localAS|peerAS|ipv4Unicast|description/{print}'
REMOTE

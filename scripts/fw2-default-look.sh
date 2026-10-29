#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
echo "-- kinds --"
kubectl --context admin@eda-compute-cluster api-resources | awk '/routed|bgppeer|bgpgroup|interface /{print}'
echo "-- isl interface --"
$K get interfaces.interfaces.eda.nokia.com spine1-ethernet-1-1 -o yaml | awk 'NR<=80'
echo "-- routed --"
$K get routedinterfaces.services.eda.nokia.com 2>/dev/null | head
echo "-- bgpgroup --"
$K get bgpgroups.protocols.eda.nokia.com
REMOTE

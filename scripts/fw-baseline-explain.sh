#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K explain defaultrouter.spec.bgp
echo "---- peer l2 ----"
$K explain defaultbgppeer.spec.l2VPNEVPN
echo "---- group l2 ----"
$K explain defaultbgpgroup.spec.l2VPNEVPN
echo "---- peer interface ----"
$K explain defaultbgppeer.spec.interface
echo "---- system interface kinds in pan ----"
$K -n clab-pan-d3l get systeminterfaces,interfaces.interfaces.eda.nokia.com -o name | head
$K api-resources | awk 'BEGIN{IGNORECASE=1} /systeminterface|system0/{print}'
REMOTE

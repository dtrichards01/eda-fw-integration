#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
$K explain interface.interfaces.eda.nokia.com.spec | head -n 80
echo "----"
$K get interface.interfaces.eda.nokia.com leaf1-ethernet-1-5 -o jsonpath='{.spec}'
echo
echo "---- crds ----"
$K get crd interfaces.interfaces.eda.nokia.com -o jsonpath='{.spec.versions[0].schema.openAPIV3Schema.properties.spec}' | python3 -c 'import json,sys; d=json.load(sys.stdin); print("\n".join(sorted(d.get("properties",{}))))'
REMOTE

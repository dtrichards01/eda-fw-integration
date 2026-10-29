#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- dcgw interfaces --"
$K -n clab-srl-leaf-spine-dcgw get interfaces.interfaces.eda.nokia.com -o custom-columns=NAME:.metadata.name,ENC:.spec.encapType,L:.metadata.labels --no-headers | head -n 40
echo "-- dcgw default bgp peer interface kinds --"
$K -n clab-srl-leaf-spine-dcgw get defaultbgppeers.protocols.eda.nokia.com -o custom-columns=NAME:.metadata.name,IF:.spec.interface,KIND:.spec.interfaceKind,IP:.spec.peerIP,STATE:.status.sessionState
echo "-- fabric status keys --"
$K -n clab-pan-d3l get fabric pan-d3l -o jsonpath='{.status}' | python3 -c 'import json,sys; d=json.load(sys.stdin); print(list(d)[:40]); print(json.dumps({k:d[k] for k in d if k in ("operationalState","health","conditions")}, indent=1)[:1500])'
REMOTE

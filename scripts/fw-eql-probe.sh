#!/bin/bash
# Read-only: FortiGate 2 spine objects as EDA sees them (intent output is not in kubectl).
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
TB="$K -n eda-system exec deploy/eda-toolbox -- timeout 20 edactl -n clab-pan-d3l query -l 20 -o json"
for q in \
  ".namespace.resources.cr.routing_eda_nokia_com.v1alpha1.defaultinterface fields [ name, spec.defaultRouter, spec.interface ]" \
  ".namespace.resources.cr.protocols_eda_nokia_com.v1alpha1.defaultbgppeer fields [ name, spec.peerIP, spec.group ]" \
  ".namespace.resources.cr.protocols_eda_nokia_com.v1alpha1.defaultbgpgroup fields [ name ]" \
  ".namespace.node.srl.network-instance.protocols.bgp.neighbor fields [ peer-address, session-state, peer-as ] where ( .namespace.node.name = \"spine1\" or .namespace.node.name = \"spine2\" )" ; do
  echo "-- $q"
  $TB "$q" 2>&1 | python3 -c '
import json,sys
raw=sys.stdin.read()
try:
    rows=json.loads(raw)
except Exception:
    print(raw[:300]); sys.exit()
for r in rows:
    s=json.dumps(r)
    if "fortigate" in s or "10.23." in s or "10.24." in s:
        print(s[:260])
print("rows", len(rows))
'
done
REMOTE

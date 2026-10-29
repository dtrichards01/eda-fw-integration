#!/bin/bash
# Read-only: why the firewall VNETs are Degraded. State CRs for the VNET and its children.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
for kind in virtualnetworkstates routerstates irbinterfacestates vlanstates bridgedomainstates; do
  echo "=================== $kind"
  $K get $kind.services.eda.nokia.com -o json 2>&1 | python3 -c '
import json,sys
raw=sys.stdin.read()
try: doc=json.loads(raw)
except Exception: print("   ", raw[:200].strip()); sys.exit()
for i in doc.get("items",[]):
    n=i["metadata"]["name"]
    if not any(x in n for x in ("pan-","fg-","palo","fortigate")): continue
    print("--",n)
    print("   spec  ",json.dumps(i.get("spec") or {})[:700])
    print("   status",json.dumps(i.get("status") or {})[:700])
'
done
REMOTE

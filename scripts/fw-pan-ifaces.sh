#!/bin/bash
# Read-only: Firewall Interface objects and the Palo Alto view of its ports.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "== firewall interfaces"
$K -n $NS get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,PORT:.spec.name,ADDR:.spec.address,VNET:.spec.attachment.virtualNetwork,STATE:.status.operationalState,DEL:.metadata.deletionTimestamp
echo "== palo-alto report interfaces"
$K -n $NS get firewallreports.firewall.eda.labs palo-alto -o json 2>/dev/null | python3 -c '
import json,sys
s=json.load(sys.stdin).get("spec",{})
print("ports", s.get("ports"))
for i in s.get("interfaces",[]): print(i)'
echo "== palo-alto pushed annotation"
$K -n $NS get firewalls.firewall.eda.labs palo-alto -o json | python3 -c '
import json,sys
a=json.load(sys.stdin)["metadata"].get("annotations",{})
print({k:v[:300] for k,v in a.items() if "firewall" in k})'
echo "== pan virtual networks"
$K -n $NS get virtualnetworks pan-inside pan-outside -o custom-columns=NAME:.metadata.name,STATE:.status.operationalState
REMOTE

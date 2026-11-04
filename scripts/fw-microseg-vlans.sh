#!/bin/bash
# Read-only: how clients attach in each pan-d3l VNET (VLAN objects), and the group tag pools.
set -u
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
for v in pan-inside pan-outside fg-inside fg-outside; do
  echo "== vnet $v"
  $K -n $NS get virtualnetworks.services.eda.nokia.com $v -o json | python3 -c '
import json,sys
s=json.load(sys.stdin)["spec"]
print(" keys", sorted(s.keys()))
for i in s.get("vlans") or []: print(" vlan", i.get("name"), json.dumps(i.get("spec")))
for i in s.get("irbInterfaces") or []: print(" irb", i.get("name"), [a.get("ipv4Address",{}).get("ipPrefix") for a in i["spec"].get("ipAddresses",[])])'
done
echo "== VLAN CRs (derived)"
$K -n $NS get vlans.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,BD:.spec.bridgeDomain,SEL:.spec.interfaceSelector,VLAN:.spec.vlanID 2>/dev/null
echo "== interfaces labelled for clients"
$K -n $NS get interfaces.interfaces.eda.nokia.com --show-labels 2>/dev/null | grep -E "ethernet-1-3|ethernet-1-6" 
echo "== group tag pools"
for p in group-tag-pool-global group-tag-pool-local; do
  $K -n $NS get indexallocationpools.core.eda.nokia.com $p -o jsonpath='{.metadata.name} {.spec}{"\n"}'
done
echo "== no-tag grouptag?"
$K get grouptags.microsegmentation.eda.nokia.com -A 2>&1 | head
REMOTE

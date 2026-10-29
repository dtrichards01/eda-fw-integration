#!/bin/bash
# Read-only: is the firewall app installed and are its CRDs and UI present.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
echo "== appinstallers"
$K get appinstallers -A 2>&1 | tail -10
for a in $($K -n eda-system get appinstallers -o name 2>/dev/null); do
  echo "== $a"
  $K -n eda-system get "$a" -o json | python3 -c '
import json,sys
o=json.load(sys.stdin)
print("spec apps:", json.dumps(o.get("spec",{}).get("apps"))[:400])
print("status:", json.dumps(o.get("status",{}))[:1200])'
done
echo "== installed apps"
$K get apps.core.eda.nokia.com -A 2>&1 | grep -i -E "firewall|NAME" | head
$K get installedapps -A 2>&1 | head -20
echo "== firewall CRDs"
$K get crd | grep firewall.eda.labs
echo "== firewall CRs"
$K -n clab-pan-d3l get firewalls.firewall.eda.labs 2>&1 | head
REMOTE

#!/bin/bash
# Read-only: are Firewall and FirewallInterface status queryable with EQL,
# and which keys does the UI read from an ui-render entry.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
TB="$K -n eda-system exec deploy/eda-toolbox -- timeout 20 edactl -n clab-pan-d3l query -l 5 -o json"
P=.namespace.resources.cr.firewall_eda_labs.v1alpha1
if [ "${UI_ONLY:-1}" = 1 ]; then
  F=/tmp/eda-ui.js
  $K -n eda-system exec deploy/eda-api -- cat /app/views/assets/index-Dj3rBqf7.js > $F
  echo "-- uiRender consumers"
  grep -o '.\{250\}uiRender.\{450\}' $F | grep -v 'e.uiRender=(0,W.get)' | head -4
  rm -f $F
  exit 0
fi
for q in \
  "$P.firewall" \
  "$P.firewall fields [ name, status.operationalState, status.health ]" \
  "$P.firewall.status" \
  ".namespace.resources.cr-status.firewall_eda_labs.v1alpha1.firewall" \
  "$P.firewallinterface fields [ name, status.operationalState ]" \
  "$P.firewallreport fields [ name, spec.health, spec.operationalState ]" \
  "$P.firewallinventory fields [ spec.firewall, spec.type, spec.value ]" ; do
  echo "-- $q"
  $TB "$q" 2>&1 | grep -v -E "^(Usage|  -|Flags|Global|Aliases|Examples|  edactl|edactl|\s*$)" | tr -d "\n" | cut -c1-600
  echo
done
echo "-- state db paths"
$K -n eda-system exec deploy/eda-toolbox -- timeout 20 edactl -n clab-pan-d3l query -l 3 -o json ".namespace.resources.cr-status" 2>&1 | tr -d "\n" | cut -c1-300; echo
F=/tmp/eda-ui.js
$K -n eda-system exec deploy/eda-api -- cat /app/views/assets/index-Dj3rBqf7.js > $F
echo "-- ui-render consumers"
grep -o '.\{200\}[^a-zA-Z]dVe[^a-zA-Z=].\{400\}' $F | head -3
echo "-- tooltip near render"
grep -o 'ui-render.\{0,40\}\|tooltip.\{0,60\}field' $F | sort -u | head -10
rm -f $F
REMOTE

#!/bin/bash
# Read-only: FortiGate 2 demo prerequisites and EQL visibility of app status.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "== virtualnetworks"
$K -n $NS get virtualnetworks.services.eda.nokia.com 2>&1
echo "== bridgedomains"
$K -n $NS get bridgedomains.services.eda.nokia.com -L services.eda.nokia.com/virtualnetwork 2>&1
echo "== default interfaces / bgp groups / peers / policies"
$K -n $NS get defaultinterfaces.routing.eda.nokia.com 2>&1
$K -n $NS get defaultbgpgroups.protocols.eda.nokia.com 2>&1
$K -n $NS get defaultbgppeers.protocols.eda.nokia.com 2>&1
$K -n $NS get policys.routingpolicies.eda.nokia.com 2>&1
echo "== spine e1-3 / leaf e1-7 interfaces"
$K -n $NS get interfaces.interfaces.eda.nokia.com 2>&1 | grep -E "NAME|ethernet-1-3|ethernet-1-7" || true
echo "== EQL via toolbox"
TB=$($K -n eda-system get pods -l eda.nokia.com/app=eda-toolbox -o name 2>/dev/null | head -1)
[ -z "$TB" ] && TB=deploy/eda-toolbox
for q in \
  '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall' \
  '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall.status' \
  '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall.status.tenants' \
  '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall.status.networking' \
  '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall.status where (.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall.name = "fortigate-2")' ; do
  echo "-- $q"
  $K -n eda-system exec "$TB" -- timeout 20 edactl -n clab-pan-d3l query -o json "$q" 2>&1 | grep -v -E "^(Usage|  |Flags|Global|Aliases|Examples|edactl|$)" | head -40
done
REMOTE

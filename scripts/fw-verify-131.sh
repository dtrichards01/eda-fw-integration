#!/bin/bash
# Read-only check after the v1.3.1 app and v1.3.2 collector rollout.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "== collector"
$K -n eda-system get deploy eda-fwstatus -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
$K -n eda-system get pods -l app=eda-fwstatus --no-headers
$K -n eda-system logs deploy/eda-fwstatus --since=90s | grep -i -E "warn|panic|error" | cut -c1-250 | tail -6
echo "== reports"
$K -n $NS get firewallreports -o custom-columns=NAME:.metadata.name,CHECKED:.spec.lastChecked,STATE:.spec.operationalState,HEALTH:.spec.health,BGP:.spec.bgp
echo "== fortigate-2 fabric objects"
for r in defaultinterfaces defaultbgpgroups defaultbgppeers policies.routingpolicies.eda.nokia.com; do
  echo "-- $r"
  $K -n $NS get $r -o name 2>&1 | grep -i -E "fortigate|fg2|error" || true
done
echo "== all default interfaces and peers"
$K -n $NS get defaultinterfaces -o custom-columns=NAME:.metadata.name,ROUTER:.spec.defaultRouter,IF:.spec.interface,IP:.spec.ipv4Addresses[*].ipPrefix,OWNER:.metadata.labels 2>&1 | cut -c1-220
$K -n $NS get defaultbgppeers -o custom-columns=NAME:.metadata.name,PEER:.spec.peerIP,GROUP:.spec.group,LABELS:.metadata.labels 2>&1 | cut -c1-220
echo "== FirewallInterface fortigate-2-local status"
$K -n $NS get firewallinterface fortigate-2-local -o jsonpath='{.status}' | cut -c1-600; echo
REMOTE

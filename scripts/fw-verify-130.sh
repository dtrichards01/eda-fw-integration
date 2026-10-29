#!/bin/bash
# Read-only check after the v1.3.0 rollout.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
sleep 75
echo "== collector log"
$K -n eda-system logs deploy/eda-fwstatus --since=3m | tail -20
echo "== pods"
$K -n eda-system get pods -l app=eda-fwstatus
echo "== reports"
for r in $($K -n $NS get firewallreports -o name); do
  $K -n $NS get "$r" -o jsonpath='{.metadata.name} tenants={.spec.tenants} health={.spec.health}{"\n"}'
done
echo "== firewalls"
$K -n $NS get firewalls -o custom-columns=NAME:.metadata.name,PEERING:.spec.peering
echo "== interface vendor-pushed"
$K -n $NS get firewallinterfaces -o jsonpath='{range .items[*]}{.metadata.name} {.metadata.annotations.firewall\.eda\.labs/vendor-pushed}{"\n"}{end}'
echo "== transactions"
$K -n $NS get transactions --sort-by=.metadata.creationTimestamp 2>/dev/null | tail -4 || true
REMOTE

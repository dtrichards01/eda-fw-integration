#!/bin/bash
# Scope each firewall VNET router to its own leaf: label leaf1 firewall-zone=inside and leaf2
# firewall-zone=outside, then apply pan-d3l-vnets.yaml whose routers select those labels.
# Backs up the live VNETs to ~/fw-zone-backup on .51 first. "check" only reads state.
set -eu
MODE=${1:-apply}
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
O="-i $SSH -o StrictHostKeyChecking=accept-new"
if [ "$MODE" = apply ]; then
  tr -d '\r' < /mnt/c/Users/darrenri/Projects/eda-fw-integration/pan-d3l-vnets.yaml > /tmp/pan-d3l-vnets.yaml
  scp $O -q /tmp/pan-d3l-vnets.yaml nokia@100.124.186.51:/tmp/pan-d3l-vnets.yaml
  rm -f /tmp/pan-d3l-vnets.yaml
fi
ssh $O nokia@100.124.186.51 "MODE=$MODE bash -s" << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
VNETS="pan-inside pan-outside fg-inside fg-outside"
if [ "$MODE" = apply ]; then
  echo "== who manages the leaf TopoNodes"
  for n in leaf1 leaf2; do
    $K get toponode $n -o json | python3 -c '
import json,sys
m=json.load(sys.stdin)["metadata"]
print(" ",m["name"],"owners",[o.get("kind")+"/"+o.get("name") for o in m.get("ownerReferences") or []],"managers",sorted({f.get("manager") for f in m.get("managedFields") or []}))'
  done
  B=~/fw-zone-backup; mkdir -p $B
  for v in $VNETS; do $K get virtualnetwork $v -o yaml > $B/$v.yaml; done
  $K get toponode leaf1 leaf2 -o yaml > $B/toponodes.yaml
  echo "== backup in $B"
  echo "== label leaves"
  $K label toponode leaf1 firewall-zone=inside --overwrite
  $K label toponode leaf2 firewall-zone=outside --overwrite
  echo "== server dry run"
  if ! $K apply --dry-run=server -f /tmp/pan-d3l-vnets.yaml; then echo "dry run failed, nothing applied"; exit 1; fi
  echo "== apply"
  $K apply -f /tmp/pan-d3l-vnets.yaml
  echo "== waiting 60s for the transaction"
  sleep 60
fi
echo "== leaf labels"
$K get toponode leaf1 leaf2 -L firewall-zone --no-headers | awk '{print "  "$1" firewall-zone="$NF}'
echo "== VNET status"
for v in $VNETS; do
  $K get virtualnetwork $v -o json | python3 -c '
import json,sys
d=json.load(sys.stdin); s=d.get("status") or {}
sel=[r["spec"].get("nodeSelectors") for r in d["spec"].get("routers") or []]
print("  %-12s %-9s nodes=%s selectors=%s" % (d["metadata"]["name"], s.get("operationalState"), s.get("nodes"), sel))'
done
echo "== recent transactions"
kubectl --context admin@eda-compute-cluster -n eda-system exec deploy/eda-toolbox -- edactl transaction 2>&1 | tail -3
for leaf in leaf1 leaf2; do
  echo "== $leaf firewall VRFs and IRBs"
  for ni in palo-alto palo-alto-out fortigate fortigate-out pan-inside pan-outside fg-inside fg-outside; do
    st=$(docker exec clab-pan-d3l-$leaf sr_cli "info from state network-instance $ni oper-state" 2>/dev/null | awk '/oper-state/ {print $2; exit}')
    [ -z "$st" ] && { echo "  $ni absent"; continue; }
    irb=$(docker exec clab-pan-d3l-$leaf sr_cli "info from state network-instance $ni interface * oper-state" 2>/dev/null | awk '/interface/ {i=$2} /oper-state/ && i {printf "%s=%s ", i, $2; i=""}')
    echo "  $ni $st $irb"
  done
done
ip_of() { docker exec clab-pan-d3l-$1 ip -4 -o addr show dev eth1 2>/dev/null | awk '{split($4,a,"/"); print a[1]; exit}'; }
for pair in "client1 client2" "client3 client4"; do
  set -- $pair
  echo "== ping $1 -> $2"
  docker exec clab-pan-d3l-$1 ping -c 3 -W 1 "$(ip_of $2)" 2>&1 | grep -E "transmitted" | sed 's/^/  /'
done
REMOTE

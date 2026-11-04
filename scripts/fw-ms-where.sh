#!/bin/bash
# Read-only: microsegmentation platform notes, and on Talos #2 the MS app, GBP resources, node types and host load.
f=/mnt/c/Users/darrenri/.cursor/skills/eda/microsegmentation-reference.md
grep -n -iE "d3l|d2l|h4|platform|hardware|7220|7250|talos|namespace|install|support|gbp" "$f" | cut -c1-260 | head -30
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
K="kubectl --context admin@eda-compute-cluster"
echo "== host load"; uptime; free -g | head -2
echo "== MS / GBP CRDs"
$K get crd 2>/dev/null | grep -iE "microseg|grouptag|association" | awk '{print "  "$1}'
for r in grouptags associationpolicies microsegmentationpolicies; do
  echo "== $r"; $K get $r -A 2>/dev/null | awk '{print "  "$1, $2}' | sort | uniq -c | head -8
done
echo "== apps"
$K get appinstallers -A 2>/dev/null | head -12
echo "== toponode platforms"
for ns in clab-srl-leaf-spine-dcgw clab-pan-d3l; do
  echo "-- $ns"
  $K -n $ns get toponodes -o custom-columns=N:.metadata.name,P:.spec.platform,V:.spec.version --no-headers 2>/dev/null | awk '{print "  "$0}'
done
echo "== containers per lab"
docker ps --format '{{.Names}}' | sed -E 's/^(clab-[^-]+(-[^-]+)*)-[^-]+$/\1/' | cut -d- -f1-4 | sort | uniq -c
REMOTE

#!/bin/bash
# Redeploy pan-d3l with fresh SR Linux configs and let EDA onboard the nodes again.
# The saved configs pointed gNMI at the EDA TLS profile, which a new container cannot load,
# so nothing listened on 57410. Fresh configs listen on 57400 for onboarding.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
LAB=/home/nokia/pan-d3l
NODES="leaf1 leaf2 spine1 spine2"
state() {
  $K get toponodes -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    s=i.get("status") or {}
    print(" ",i["metadata"]["name"],s.get("node-state"),s.get("npp-state"),"onBoarded=%s" % i["spec"].get("onBoarded"))'
}
echo "== redeploy with fresh node configs"
cd $LAB
containerlab deploy -t $LAB/pan-d3l.clab.yml --reconfigure > $LAB/deploy.log 2>&1 || { tail -20 $LAB/deploy.log; exit 1; }
grep -cE "clab-pan-d3l-.*running" $LAB/deploy.log | sed 's/^/  running nodes: /'
echo "== waiting for gNMI 57400 on the switches"
for i in $(seq 1 30); do
  up=0
  for n in $NODES; do
    docker exec clab-pan-d3l-$n bash -c "ss -ltn 2>/dev/null | grep -q ':57400 '" && up=$((up+1))
  done
  [ $up -eq 4 ] && break
  sleep 10
done
echo "  listening on 57400: $up of 4"
echo "== re-onboard in EDA"
for n in $NODES; do
  $K patch toponode $n --type merge -p '{"spec":{"onBoarded":false}}'
done
echo "== waiting for Synced"
for i in $(seq 1 48); do
  out=$(state)
  synced=$(echo "$out" | grep -c " Synced ")
  [ "$synced" -eq 4 ] && break
  sleep 15
done
echo "$out"
echo "== zone labels"
$K label toponode leaf1 firewall-zone=inside --overwrite
$K label toponode leaf2 firewall-zone=outside --overwrite
echo "== listening after onboarding"
for n in $NODES; do
  printf "  %s: %s\n" "$n" "$(docker exec clab-pan-d3l-$n bash -c "ss -ltn 2>/dev/null | grep -oE ':574[0-9]{2} ' | tr -d ' ' | sort -u | tr '\n' ' '")"
done
echo "== bridge members"
for br in br-pan-inside br-pan-outside br-fg-data br-fg-outside br-fg2-inside br-fg2-outside; do
  printf "  %s: %s\n" "$br" "$(ip -o link show master $br 2>/dev/null | awk -F': ' '{print $2}' | cut -d@ -f1 | tr '\n' ' ')"
done
REMOTE

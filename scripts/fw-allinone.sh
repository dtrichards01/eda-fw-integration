#!/bin/bash
# All-in-one pan-d3l rebuild: routed firewall links, zone VRFs, clients in containerlab.
# Usage: fw-allinone.sh preflight|rebuild|apply|verify
#   preflight  read-only: server dry run of the EDA files, containerlab access, host bridges
#   rebuild    destroy fw-image-check and pan-d3l (lab dirs kept), remove the manual clients,
#              redeploy pan-d3l from the new topology
#   apply      wait for the nodes in EDA, then apply interfaces, VNETs + policy, firewall NICs
#   verify     read-only: VNETs, leaf BGP and routes, firewall status, client pings
set -eu
MODE=${1:?mode}
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
O="-i $SSH -o StrictHostKeyChecking=accept-new"
STAGE=/tmp/allinone
rm -rf "$STAGE"; mkdir -p "$STAGE"
for f in pan-d3l.clab.yml pan-d3l-interfaces.yaml pan-d3l-vnets.yaml pan-d3l-fw-classic.yaml start-fw-vms.sh; do
  tr -d '\r' < "$ROOT/$f" > "$STAGE/$f"
done
ssh $O nokia@100.124.186.51 "rm -rf /tmp/allinone && mkdir -p /tmp/allinone"
scp $O -q "$STAGE"/* nokia@100.124.186.51:/tmp/allinone/
rm -rf "$STAGE"
ssh $O nokia@100.124.186.51 "MODE=$MODE bash -s" << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
S=/tmp/allinone
LAB=/home/nokia/pan-d3l
CLAB="containerlab"

nodes_state() {
  $K get toponodes -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    s=i.get("status") or {}
    print(" ",i["metadata"]["name"],s.get("node-state") or s.get("nodeState"),s.get("npp-state") or s.get("nppState"),s.get("operatingSystem",""),s.get("version",""))'
}

case "$MODE" in
preflight)
  echo "== containerlab"
  $CLAB version 2>&1 | grep -E "version|Error|password" | head -3
  $CLAB inspect -t $LAB/pan-d3l.clab.yml 2>&1 | grep -cE "clab-pan-d3l-" | sed 's/^/  clab nodes: /'
  echo "== host bridges"
  for br in br-pan-inside br-pan-outside br-fg-data br-fg-outside br-fg2-inside br-fg2-outside; do
    printf "  %s: %s\n" "$br" "$(ip -o link show master $br 2>/dev/null | awk -F': ' '{print $2}' | cut -d@ -f1 | tr '\n' ' ')"
  done
  echo "== topology syntax"
  $CLAB graph -t $S/pan-d3l.clab.yml --mermaid 2>&1 | grep -ciE "error" | sed 's/^/  errors: /' || true
  echo "== server dry run"
  $K apply --dry-run=server -f $S/pan-d3l-interfaces.yaml 2>&1 | sed 's/^/  /'
  $K apply --dry-run=server -f $S/pan-d3l-vnets.yaml 2>&1 | sed 's/^/  /'
  $K apply --dry-run=server -f $S/pan-d3l-fw-classic.yaml 2>&1 | sed 's/^/  /'
  echo "== EDA nodes"
  nodes_state
  ;;
rebuild)
  set -e
  install -m 755 $S/start-fw-vms.sh /home/nokia/fw-vms/start-fw-vms.sh
  echo "== host bridges and VXLAN"
  bash /home/nokia/fw-vms/start-fw-vms.sh
  echo "== remove the manual clients"
  docker rm -f clab-pan-d3l-client3 clab-pan-d3l-client4 clab-pan-d3l-client5 clab-pan-d3l-client6 2>&1 | sed 's/^/  /' || true
  echo "== destroy fw-image-check"
  $CLAB destroy -t /home/nokia/fw-image-check/fw-image-check.clab.yml 2>&1 | tail -3
  echo "== destroy pan-d3l (lab dir kept)"
  $CLAB destroy -t $LAB/pan-d3l.clab.yml 2>&1 | tail -3
  cp $LAB/pan-d3l.clab.yml $LAB/pan-d3l.clab.yml.bak-$(date +%Y%m%d%H%M)
  install -m 644 $S/pan-d3l.clab.yml $LAB/pan-d3l.clab.yml
  echo "== deploy pan-d3l"
  cd $LAB
  $CLAB deploy -t $LAB/pan-d3l.clab.yml 2>&1 | tee $LAB/deploy.log | tail -30
  echo "== bridge members after deploy"
  for br in br-pan-inside br-pan-outside br-fg-data br-fg-outside br-fg2-inside br-fg2-outside; do
    printf "  %s: %s\n" "$br" "$(ip -o link show master $br 2>/dev/null | awk -F': ' '{print $2}' | cut -d@ -f1 | tr '\n' ' ')"
  done
  ;;
apply)
  echo "== waiting for EDA nodes"
  for i in $(seq 1 40); do
    out=$(nodes_state)
    if ! echo "$out" | grep -q "NotSynced"; then break; fi
    sleep 15
  done
  echo "$out"
  echo "== interfaces"
  $K apply -f $S/pan-d3l-interfaces.yaml
  for n in leaf1-ethernet-1-4 leaf2-ethernet-1-4 leaf1-ethernet-1-5 leaf2-ethernet-1-5; do
    $K label interfaces.interfaces.eda.nokia.com $n eda.nokia.com/vnet- 2>/dev/null | sed 's/^/  /' || true
  done
  echo "== VNETs and export policy"
  $K apply -f $S/pan-d3l-vnets.yaml
  echo "== firewall interfaces"
  $K apply -f $S/pan-d3l-fw-classic.yaml
  echo "== waiting 90s for transactions and the collector"
  sleep 90
  kubectl --context admin@eda-compute-cluster -n eda-system exec deploy/eda-toolbox -- edactl transaction 2>&1 | tail -6
  ;;
verify)
  echo "== EDA nodes"
  nodes_state
  echo "== VNETs"
  for v in pan-inside pan-outside fg-inside fg-outside fg2-local fg2-remote; do
    $K get virtualnetwork $v -o json | python3 -c '
import json,sys
d=json.load(sys.stdin); s=d.get("status") or {}
print("  %-12s %-9s nodes=%s bgp=%s/%s down irb=%s/%s down routed=%s/%s down" % (d["metadata"]["name"], s.get("operationalState"), s.get("nodes"),
  s.get("numBGPPeersOperDown"), s.get("numBGPPeers"), s.get("numIRBInterfacesOperDown"), s.get("numIRBInterfaces"),
  s.get("numRoutedInterfacesOperDown"), s.get("numRoutedInterfaces")))'
  done
  for pair in "leaf1 pan-inside-vrf" "leaf2 pan-outside-vrf" "leaf1 fg-inside-vrf" "leaf2 fg-outside-vrf"; do
    set -- $pair
    echo "== $1 $2"
    docker exec clab-pan-d3l-$1 sr_cli "show network-instance $2 protocols bgp neighbor" 2>&1 | grep -E "^\| [a-z0-9]" | awk -F'|' '{print "  peer"$3"|"$5"|"$6"|"$8}'
    docker exec clab-pan-d3l-$1 sr_cli "show network-instance $2 route-table ipv4-unicast summary" 2>&1 | grep -E "^\| [0-9]" | awk -F'|' '{print "  route"$2"|"$4"|"$5"|"$7}'
  done
  echo "== firewall interfaces"
  $K get firewallinterfaces.firewall.eda.labs -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    s=i.get("status") or {}
    print("  %-20s %-9s %s" % (i["metadata"]["name"], s.get("operationalState"), s.get("message","")))'
  echo "== firewalls"
  $K get firewalls.firewall.eda.labs -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    s=i.get("status") or {}
    print("  %-12s %-9s %s %s" % (i["metadata"]["name"], s.get("operationalState"), s.get("health"), s.get("healthReason","")))'
  echo "== pings"
  for t in "client1 10.31.1.1" "client1 10.31.2.10" "client2 10.31.1.10" "client3 10.21.1.1" "client3 10.21.2.10" "client4 10.21.1.10"; do
    set -- $t
    printf "  %s -> %s: " "$1" "$2"
    docker exec clab-pan-d3l-$1 ping -c 3 -W 1 "$2" 2>&1 | grep -oE "[0-9]+% packet loss" || echo "no reply"
  done
  echo "== traceroute client1 -> client2"
  docker exec clab-pan-d3l-client1 traceroute -n -I -w 1 -q 1 -m 6 10.31.2.10 2>&1 | tail -n +2 | sed 's/^/  /'
  echo "== traceroute client3 -> client4"
  docker exec clab-pan-d3l-client3 traceroute -n -I -w 1 -q 1 -m 6 10.21.2.10 2>&1 | tail -n +2 | sed 's/^/  /'
  ;;
esac
REMOTE

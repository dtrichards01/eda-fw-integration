#!/bin/bash
# Read-only: why the pan-d3l nodes are Connected but NotSynced after the clab redeploy.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
echo "== leaf1 TopoNode status"
$K -n $NS get toponode leaf1 -o json | python3 -c '
import json,sys
d=json.load(sys.stdin); print(json.dumps(d.get("status"),indent=1)[:1500])
sp=d["spec"]; print("spec:", json.dumps({k:sp.get(k) for k in ("nodeProfile","productionAddress","onBoarded","operatingSystem","version","npp")})[:500])'
echo "== NPP pods"
$K get pods -A 2>/dev/null | grep -iE "npp" | head -8
P=$($K get pods -A -o custom-columns=NS:.metadata.namespace,N:.metadata.name --no-headers 2>/dev/null | grep -E "npp" | grep -E "leaf1|$NS" | head -1)
if [ -n "$P" ]; then
  set -- $P
  echo "== logs $2 (last 40 lines with leaf1 or errors)"
  $K -n $1 logs $2 --tail=400 2>&1 | grep -iE "leaf1|error|fail|tls|cert|x509|sync" | tail -40
fi
echo "== eda-cx / node-manager errors mentioning leaf1"
for d in eda-cx eda-npp eda-node-manager; do
  $K -n eda-system logs deploy/$d --tail=300 2>/dev/null | grep -iE "leaf1|x509|certificate" | tail -10
done
echo "== leaf1 gnmi and tls on the node"
docker exec clab-pan-d3l-leaf1 sr_cli "info system grpc-server * admin-state" 2>&1 | head -12
docker exec clab-pan-d3l-leaf1 sr_cli "info system tls server-profile * authenticate-client" 2>&1 | head -8
docker exec clab-pan-d3l-leaf1 sr_cli "show system aaa authentication session" 2>&1 | head -10
echo "== leaf1 running config size and EDA-sourced lines"
docker exec clab-pan-d3l-leaf1 sr_cli "info" 2>/dev/null | wc -l
docker exec clab-pan-d3l-leaf1 sr_cli "info" 2>/dev/null | grep -c "EDA Source CRs" || true
REMOTE

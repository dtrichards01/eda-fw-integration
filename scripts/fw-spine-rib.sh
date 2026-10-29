#!/bin/bash
# Read-only: why spine1 marks the FortiGate 2 routes invalid or not best.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
q() {
  $K -n eda-system exec deploy/eda-toolbox -- timeout 25 edactl -n $NS query -o json "$1" 2>&1 | python3 -c '
import json,sys
raw=sys.stdin.read()
try: rows=json.loads(raw)
except Exception: print(raw[:400]); sys.exit()
for r in rows:
    print(" ", {k:v for k,v in r.items() if not k.startswith(".namespace") or k.endswith("node.name")})'
}
echo "== spine local-rib 10.23.0.1/32 and 10.23.0.0/24"
q '.namespace.node.srl.network-instance.bgp-rib.afi-safi.ipv4-unicast.local-rib.route fields [ prefix, neighbor, valid-route, best-route, used-route, invalid-reason, stale-route ] where ( prefix = "10.23.0.1/32" or prefix = "10.23.0.0/24" )'
docker exec clab-pan-d3l-spine1 sr_cli "show network-instance default protocols bgp routes ipv4 prefix 10.23.0.1/32 detail" 2>&1 | head -40
REMOTE

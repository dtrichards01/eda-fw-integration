#!/bin/bash
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed -i 's/\r$//' "$ROOT/scripts/fw-vlan-global.py"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$ROOT/scripts/fw-vlan-global.py" nokia@100.124.186.51:/tmp/fw-vlan-scope.py
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
export FG_USER=$($K get secret fortigate-admin -o go-template='{{index .data "username"}}' | base64 -d | tr -d '\n')
export FG_PASS=$($K get secret fortigate-admin -o go-template='{{index .data "password"}}' | base64 -d | tr -d '\n')
python3 /tmp/fw-vlan-scope.py
unset FG_USER FG_PASS
echo "-- wait --"
sleep 20
echo "-- pings --"
docker exec clab-pan-d3l-client1 ping -c 2 -W 2 10.31.2.2 || true
docker exec clab-pan-d3l-client3 ping -c 2 -W 2 10.22.0.2 || true
docker exec clab-pan-d3l-client3 ping -c 2 -W 2 10.21.0.1 || true
docker exec clab-pan-d3l-client5 ping -c 2 -W 2 10.24.0.2 || true
docker exec clab-pan-d3l-client6 ping -c 2 -W 2 10.23.0.3 || true
REMOTE

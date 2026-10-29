#!/bin/bash
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
sed -i 's/\r$//' "$ROOT/scripts/fw-vlan-limit.py"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new "$ROOT/scripts/fw-vlan-limit.py" nokia@100.124.186.51:/tmp/fw-vlan-retry.py
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
echo "-- labels --"
$K get interface.interfaces.eda.nokia.com leaf1-ethernet-1-5 spine1-ethernet-1-3 leaf1-ethernet-1-7 -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.metadata.labels}{"\n"}{end}'
echo
echo "-- underlay --"
$K get firewall.firewall.eda.labs fortigate -o jsonpath='{.spec.peering}{"\n"}'
export FG_USER=$($K get secret fortigate-admin -o go-template='{{index .data "username"}}' | base64 -d | tr -d '\n')
export FG_PASS=$($K get secret fortigate-admin -o go-template='{{index .data "password"}}' | base64 -d | tr -d '\n')
python3 /tmp/fw-vlan-retry.py
unset FG_USER FG_PASS
REMOTE

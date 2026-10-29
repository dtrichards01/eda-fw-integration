#!/bin/bash
# Read-only: live Firewall and FirewallInterface specs (no secrets), and the clab topology file on .51.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n clab-pan-d3l"
echo "== firewalls"
$K get firewalls.firewall.eda.labs -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    s=i["spec"]; print(" ",i["metadata"]["name"],json.dumps({k:v for k,v in s.items() if k!="management"}), "mgmt", (s.get("management") or {}).get("url"))'
echo "== firewall interfaces"
$K get firewallinterfaces.firewall.eda.labs -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    print(" ",i["metadata"]["name"],json.dumps(i["spec"]))'
echo "== /home/nokia/pan-d3l/pan-d3l.clab.yml differs from repo copy?"
md5sum /home/nokia/pan-d3l/pan-d3l.clab.yml
ls /home/nokia/pan-d3l/
REMOTE
md5sum /mnt/c/Users/darrenri/Projects/eda-fw-integration/pan-d3l.clab.yml
tr -d '\r' < /mnt/c/Users/darrenri/Projects/eda-fw-integration/pan-d3l.clab.yml | md5sum

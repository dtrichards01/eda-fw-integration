#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' "$ROOT/firewall/deploy/collector.yaml" "$ROOT/firewall/examples/04-reports.yaml"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/firewall/examples/04-reports.yaml" \
  "$ROOT/firewall/deploy/collector.yaml" \
  nokia@100.124.186.51:/tmp/
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl apply -f /tmp/04-reports.yaml
kubectl apply -f /tmp/collector.yaml
sleep 8
echo "-- report status script --"
kubectl -n eda-system exec eda-toolbox-5bc8bd58bd-fqdnp -- edactl -n clab-pan-d3l query -o json '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall' > /tmp/fw-eql2.json
python3 - << 'PY'
import json
rows=json.load(open("/tmp/fw-eql2.json"))
for row in rows:
    st=row.get("status") or {}
    print(row.get("name"), st.get("operationalState"), st.get("health"))
PY
echo "-- collector --"
kubectl -n eda-system get deploy eda-fwstatus -o wide
kubectl -n eda-system get pods -l app=eda-fwstatus -o wide
REMOTE

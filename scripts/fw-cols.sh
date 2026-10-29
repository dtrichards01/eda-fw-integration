#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
TB=eda-toolbox-5bc8bd58bd-fqdnp
base='.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall'
for f in deviations.count spec.management.url spec.vendor status.operationalState status.health; do
  echo "== $f =="
  if kubectl -n eda-system exec "$TB" -- edactl -n clab-pan-d3l query -o json "${base}.${f}" > /tmp/col.json 2>/tmp/col.err; then
    python3 -c 'print(open("/tmp/col.json").read()[:180].replace("\n"," "))'
  else
    python3 -c 'print(open("/tmp/col.err").read()[:300].replace("\n"," "))'
  fi
done
REMOTE

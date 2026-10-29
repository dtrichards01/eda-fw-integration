#!/bin/bash
# Read-only: diff the generated interface CRD and pysrc against the repo.
SRC=/mnt/c/Users/darrenri/Projects/eda-fw-integration
GEN=/tmp/fw-gen
for f in firewall/crds/firewall.eda.labs_firewallinterfaces.yaml firewall/api/v1alpha1/pysrc/constants.py firewall/api/v1alpha1/pysrc/firewallinterface.py; do
  echo "== $f"
  diff <(sed 's/\r$//' "$SRC/$f") "$GEN/$f" | head -30
done

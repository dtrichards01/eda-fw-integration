#!/bin/bash
# Copy the generated Firewall and FirewallInterface files from /tmp/fw-gen
# into the repo. OpenAPI goes through fw-oas-merge.py. Report files stay.
set -eu
SRC=/mnt/c/Users/darrenri/Projects/eda-fw-integration
GEN=/tmp/fw-gen
for kind in firewalls firewallinterfaces; do
  cp "$GEN/firewall/crds/firewall.eda.labs_$kind.yaml" "$SRC/firewall/crds/"
  cp "$GEN/firewall/openapiv3/eda_column_printers_firewall.eda.labs_$kind.json" "$SRC/firewall/openapiv3/" 2>/dev/null || true
  python3 "$SRC/scripts/fw-oas-merge.py" \
    "$GEN/firewall/openapiv3/eda_oas_firewall.eda.labs_$kind.json" \
    "$SRC/firewall/openapiv3/eda_oas_firewall.eda.labs_$kind.json"
done
cp "$GEN/firewall/api/v1alpha1/zz_generated.deepcopy.go" "$SRC/firewall/api/v1alpha1/"
cp "$GEN"/firewall/api/v1alpha1/pysrc/*.py "$SRC/firewall/api/v1alpha1/pysrc/"
cd "$SRC/firewall"
grep -c ui-render openapiv3/eda_oas_firewall.eda.labs_firewalls.json openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json
grep -c '"eql"' openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json
grep -c '"gvr"' openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json

#!/bin/bash
# Generate the Firewall and FirewallInterface schemas with edabuilder, copy them into the repo,
# write the hand-made FirewallPolicyReport CRD and OpenAPI, and show the Firewall policy fields.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
perl -pi -e 's/\r+$//' "$ROOT"/scripts/fw-gen-compare.sh "$ROOT"/scripts/fw-gen-apply.sh "$ROOT"/scripts/fw-oas-merge.py \
  "$ROOT"/scripts/fw-policy-report-crd.py "$ROOT"/firewall/api/v1alpha1/*.go
rm -f "$ROOT"/firewall/api/v1alpha1/pysrc/firewallpolicysource.py
bash "$ROOT/scripts/fw-gen-compare.sh" || true
bash "$ROOT/scripts/fw-gen-apply.sh" || true
python3 "$ROOT/scripts/fw-policy-report-crd.py"
cd "$ROOT"
python3 - << 'PY'
import json
oas = json.load(open("firewall/openapiv3/eda_oas_firewall.eda.labs_firewalls.json"))
spec = oas["properties"]["spec"]["properties"]
for name in ("policyGeneration", "policyScope"):
    p = spec.get(name, {})
    print("  spec.%s" % name, p.get("type"), p.get("enum") or "", p.get("default") or "", p.get("pattern") or "")
PY
echo "deepcopy FirewallPolicySource refs: $(grep -c FirewallPolicySource firewall/api/v1alpha1/zz_generated.deepcopy.go || true)"
ls firewall/api/v1alpha1/pysrc/
grep -rn -i policysource firewall/api firewall/crds firewall/openapiv3 || echo "no policysource left in api, crds, openapiv3"

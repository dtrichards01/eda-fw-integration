#!/bin/bash
# Apply the generated schema, then check renders, autocompletes, and vtepAddress.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' "$ROOT/scripts/fw-gen-apply.sh" "$ROOT/scripts/fw-oas-merge.py" "$ROOT/scripts/fw-oas-check.py"
[ "${SKIP_APPLY:-}" = 1 ] || bash "$ROOT/scripts/fw-gen-apply.sh" || true
cd "$ROOT"
echo "query autocompletes: $(grep -c '"query"' firewall/openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json)"
python3 scripts/fw-oas-check.py
python3 - << 'PY'
import json, yaml
oas = json.load(open("firewall/openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json"))
adv = oas["properties"]["spec"]["properties"]["advanced"]["properties"]
print("oas vtepAddress:", json.dumps(adv.get("vtepAddress"))[:300])
crd = yaml.safe_load(open("firewall/crds/firewall.eda.labs_firewallinterfaces.yaml"))
props = crd["spec"]["versions"][0]["schema"]["openAPIV3Schema"]["properties"]["spec"]["properties"]["advanced"]["properties"]
print("crd vtepAddress:", "vtepAddress" in props)
PY
bash "$ROOT/scripts/fw-test.sh"

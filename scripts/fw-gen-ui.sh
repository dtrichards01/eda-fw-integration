#!/bin/bash
# Generate in a temp copy and show how the Firewall Interface visibleif and condition hints render.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
perl -pi -e 's/\r+$//' "$ROOT/scripts/fw-gen-compare.sh"
bash "$ROOT/scripts/fw-gen-compare.sh" || true
python3 - << 'PY'
import json
oas = json.load(open("/tmp/fw-gen/firewall/openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json"))
spec = oas["properties"]["spec"]
for name in ("attachment", "bgp", "advanced"):
    p = spec["properties"][name]
    print(name, "x-eda:", json.dumps(p.get("x-eda-nokia-com")))
    print("  description:", p.get("description", "")[:200])
print("spec x-eda:", json.dumps(spec.get("x-eda-nokia-com")))
PY
grep -n -i "visib\|ui-cond" /tmp/fw-gen/firewall/crds/firewall.eda.labs_firewallinterfaces.yaml | head -5 || true

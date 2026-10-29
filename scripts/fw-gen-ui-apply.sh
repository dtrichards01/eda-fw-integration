#!/bin/bash
# Regenerate the schema with the Firewall Interface UI hints, check them in the repo OAS, then run the unit tests.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
perl -pi -e 's/\r+$//' "$ROOT/scripts/fw-gen-apply.sh" "$ROOT/scripts/fw-oas-merge.py" "$ROOT/scripts/fw-oas-check.py" "$ROOT/scripts/fw-test.sh"
bash "$ROOT/scripts/fw-gen-apply.sh" || true
cd "$ROOT"
python3 scripts/fw-oas-check.py
python3 - << 'PY'
import json
oas = json.load(open("firewall/openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json"))
spec = oas["properties"]["spec"]["properties"]
for name in ("attachment", "bgp", "advanced"):
    print(name, json.dumps(spec[name].get("x-eda-nokia-com"))[:260])
print("peerIP kept:", "peerIP" in spec["bgp"]["properties"])
print("interface autocomplete kept:", json.dumps(spec["attachment"]["properties"]["interface"].get("x-eda-nokia-com"))[:120])
PY
bash "$ROOT/scripts/fw-test.sh"

#!/bin/bash
# Regenerate schema for bgp.peerIP, confirm it is in the CRD and OAS, then run the unit tests.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
perl -pi -e 's/\r+$//' "$ROOT/scripts/fw-gen-apply.sh" "$ROOT/scripts/fw-oas-merge.py" "$ROOT/scripts/fw-oas-check.py" "$ROOT/scripts/fw-test.sh"
bash "$ROOT/scripts/fw-gen-apply.sh" || true
cd "$ROOT"
python3 scripts/fw-oas-check.py
python3 - << 'PY'
import json, yaml
oas = json.load(open("firewall/openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json"))
bgp = oas["properties"]["spec"]["properties"]["bgp"]["properties"]
print("oas peerIP:", json.dumps(bgp.get("peerIP"))[:300])
crd = yaml.safe_load(open("firewall/crds/firewall.eda.labs_firewallinterfaces.yaml"))
props = crd["spec"]["versions"][0]["schema"]["openAPIV3Schema"]["properties"]["spec"]["properties"]["bgp"]["properties"]
print("crd peerIP:", json.dumps(props.get("peerIP")))
PY
grep -rn "peerIP\|peer_ip" firewall/pysrc 2>/dev/null | head -3 || true
bash "$ROOT/scripts/fw-test.sh"

#!/bin/bash
# Confirm the FirewallInterface CRD, OAS and column printers carry configState.
set -u
cd /mnt/c/Users/darrenri/Projects/eda-fw-integration/firewall
python3 - <<'EOF'
import json, yaml
crd = yaml.safe_load(open("crds/firewall.eda.labs_firewallinterfaces.yaml"))
st = crd["spec"]["versions"][0]["schema"]["openAPIV3Schema"]["properties"]["status"]["properties"]
print("crd status:", sorted(k for k in st if k in ("configState","configDetail","observedGeneration","commitJob","appliedAt","pendingSince")))
print("crd columns:", [c["name"] for c in crd["spec"]["versions"][0].get("additionalPrinterColumns", [])])
oas = json.load(open("openapiv3/eda_oas_firewall.eda.labs_firewallinterfaces.json"))
def find(o):
    if isinstance(o, dict):
        p = o.get("properties")
        if isinstance(p, dict) and "configState" in p:
            return p["configState"]
        for v in o.values():
            r = find(v)
            if r: return r
    if isinstance(o, list):
        for v in o:
            r = find(v)
            if r: return r
cs = find(oas)
print("oas configState render:", bool(cs and cs.get("x-eda-nokia-com", {}).get("ui-render")))
print("printers:", open("openapiv3/eda_column_printers_firewall.eda.labs_firewallinterfaces.json").read()[:400])
rep = yaml.safe_load(open("crds/firewall.eda.labs_firewallreports.yaml"))
row = rep["spec"]["versions"][0]["schema"]["openAPIV3Schema"]["properties"]["spec"]["properties"]["interfaces"]["items"]["properties"]
print("report row has configState:", "configState" in row)
EOF

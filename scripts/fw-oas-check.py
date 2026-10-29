#!/usr/bin/env python3
"""Read-only: confirm the merged OpenAPI and generated files carry the v1.3.1 hints."""
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent / "firewall"
OAS = ROOT / "openapiv3"


def find(node, key, path=""):
    if isinstance(node, dict):
        for k, v in node.items():
            here = path + "." + k
            if k == key:
                yield here, v
            yield from find(v, key, here)
    elif isinstance(node, list):
        for i, v in enumerate(node):
            yield from find(v, key, "%s[%d]" % (path, i))


fw = json.loads((OAS / "eda_oas_firewall.eda.labs_firewalls.json").read_text())
status = fw["properties"]["status"]["properties"]
print("firewall status keys:", ", ".join(sorted(status)))
print("health hints:", json.dumps(status.get("health", {}).get("x-eda-nokia-com", {}))[:200])
iface = json.loads((OAS / "eda_oas_firewall.eda.labs_firewallinterfaces.json").read_text())
for path, entries in find(iface, "ui-auto-completes"):
    kinds = [e.get("type") for e in entries]
    print("autocomplete", path.replace(".properties", ""), kinds)
cols = json.loads((OAS / "eda_column_printers_firewall.eda.labs_firewalls.json").read_text())
print("columns:", [c["name"] for c in cols])
crd = (ROOT / "crds" / "firewall.eda.labs_firewalls.yaml").read_text()
print("crd healthReason:", "healthReason" in crd)

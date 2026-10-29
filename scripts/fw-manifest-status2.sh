#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
python3 - << 'PY'
import json, subprocess
raw = subprocess.check_output(["kubectl","-n","eda-system","get","manifests.core.eda.nokia.com","-o","json"])
doc = json.loads(raw)
for item in doc["items"]:
    name = item["metadata"]["name"]
    st = item.get("status") or {}
    conds = st.get("conditions") or []
    if conds:
        brief = "; ".join("%s=%s" % (c.get("type"), c.get("status")) for c in conds)
    else:
        brief = "status-keys=" + ",".join(sorted(st)) if st else "no-status"
    if name in ("firewall.eda.labs", "services.eda.nokia.com", "interfaces.eda.nokia.com"):
        print(name, brief)
print("--- all no-status ---")
for item in doc["items"]:
    st = item.get("status") or {}
    if not st.get("conditions"):
        print(item["metadata"]["name"], "keys", sorted(st))
PY
echo "-- sc logs --"
kubectl -n eda-system logs eda-sc-7444996ccf-qc458 --tail=200 | grep -i firewall | tail -30 || true
REMOTE

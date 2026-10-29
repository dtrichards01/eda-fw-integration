#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl get --raw /openapi/v3/apis/services.eda.nokia.com/v2 > /tmp/svc-oas.json
python3 - << 'PY'
import json
doc = json.load(open("/tmp/svc-oas.json"))
# kubernetes openapi v3 wrapper
raw = doc
if "spec" in doc and isinstance(doc["spec"], dict) and "paths" not in doc:
    # might be {"paths":...} already or {"openapi":}
    pass
text = json.dumps(doc)
print("bytes", len(text), "keys", list(doc)[:8])
hits = []
def walk(obj, path):
    if isinstance(obj, dict):
        x = obj.get("x-eda-nokia-com")
        if isinstance(x, dict) and "ui-auto-completes" in x:
            title = obj.get("title") or path[-80:]
            hits.append((title, x["ui-auto-completes"]))
        for k,v in obj.items():
            if k in ("description",):
                continue
            walk(v, path+"."+k)
    elif isinstance(obj, list):
        for i,v in enumerate(obj[:40]):
            walk(v, path+f"[{i}]")
walk(doc, "")
print("HITS", len(hits))
for title, ac in hits[:25]:
    s = json.dumps(ac)
    if "interface" in s.lower() or "node" in s.lower() or "eql" in s.lower() or "toponode" in s.lower():
        print("---", title)
        print(s[:1500])
PY
REMOTE

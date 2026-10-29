#!/bin/bash
set -eu
python3 - << 'PY'
import json
p="/mnt/c/Users/darrenri/Projects/eda-fw-integration/.sign/firewall.eda.labs.sigstore.json"
d=json.load(open(p))
print(type(d).__name__)
if isinstance(d, dict):
    print("keys", ",".join(sorted(d)[:30]))
    for k in ("digest","image","mediaType","payloadType"):
        if k in d:
            print(k, d[k] if not isinstance(d[k], (dict, list)) else type(d[k]).__name__)
PY

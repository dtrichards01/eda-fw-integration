#!/bin/bash
set -eu
python3 - << 'PY'
import json, os
path = os.path.expanduser("~/.docker/config.json")
print("path", path, "user", os.environ.get("USER"))
cfg = json.load(open(path))
print("top", sorted(cfg))
auths = cfg.get("auths") or {}
print("registries", sorted(auths))
gh = auths.get("ghcr.io") or {}
print("ghcr-keys", sorted(gh))
creds = cfg.get("credsStore") or cfg.get("credHelpers") or ""
print("credsStore", cfg.get("credsStore"))
print("credHelpers", cfg.get("credHelpers"))
PY

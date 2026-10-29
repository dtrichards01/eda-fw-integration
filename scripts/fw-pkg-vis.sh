#!/bin/bash
set -eu
python3 - << 'PY'
import json, base64, urllib.request
cfg = json.load(open("/home/clab/.docker/config.json"))
auth = cfg["auths"]["ghcr.io"]["auth"]
user, token = base64.b64decode(auth).decode().split(":", 1)
print("docker-user", user)

def get(url):
    req = urllib.request.Request(url, headers={
        "Authorization": "Bearer " + token,
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "fw-pkg-check",
    })
    try:
        with urllib.request.urlopen(req) as resp:
            return resp.status, json.load(resp)
    except urllib.error.HTTPError as e:
        body = e.read().decode()[:300]
        return e.code, body

for name in ("private-eda-registry/firewall", "private-eda-registry/fwstatus"):
    enc = name.replace("/", "%2F")
    code, body = get(f"https://api.github.com/user/packages/container/{enc}")
    print("pkg", name, code)
    if isinstance(body, dict):
        print(" visibility", body.get("visibility"))
        print(" repo", (body.get("repository") or {}).get("full_name"))
    else:
        print(" body", body)
PY

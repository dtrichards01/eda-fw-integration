#!/usr/bin/env python3
"""Push the staged v1.2.9 catalog commit through the GitHub API."""
import base64
import json
import pathlib
import subprocess

REPO = "dtrichards01/private-catalog-eda"
ROOT = pathlib.Path("/tmp/fw-catalog-pub")
PARENT = "2014239513475fc56500dae97f9391dde6983fc7"
FILES = [
    "apps/firewall.eda.labs/docs/CHANGELOG.md",
    "apps/firewall.eda.labs/docs/README.md",
    "apps/firewall.eda.labs/docs/SUMMARY.md",
    "apps/firewall.eda.labs/manifest.yaml",
    "apps/firewall.eda.labs/sigstore.json",
]


def gh(method, path, payload=None):
    cmd = ["gh", "api", "-X", method, path]
    data = None
    if payload is not None:
        cmd += ["--input", "-"]
        data = json.dumps(payload).encode()
    result = subprocess.run(cmd, input=data, capture_output=True)
    if result.returncode != 0:
        raise SystemExit(result.stderr.decode()[:800])
    if not result.stdout.strip():
        return {}
    return json.loads(result.stdout)


parent = gh("GET", "repos/%s/git/commits/%s" % (REPO, PARENT))
items = []
for rel in FILES:
    raw = (ROOT / rel).read_bytes()
    blob = gh("POST", "repos/%s/git/blobs" % REPO, {
        "content": base64.b64encode(raw).decode(),
        "encoding": "base64",
    })
    items.append({"path": rel, "mode": "100644", "type": "blob", "sha": blob["sha"]})
tree = gh("POST", "repos/%s/git/trees" % REPO, {
    "base_tree": parent["tree"]["sha"],
    "tree": items,
})
commit = gh("POST", "repos/%s/git/commits" % REPO, {
    "message": "Published app firewall.eda.labs version 'v1.2.9'",
    "tree": tree["sha"],
    "parents": [PARENT],
})
ref = gh("PATCH", "repos/%s/git/refs/heads/main" % REPO, {"sha": commit["sha"]})
print("main", ref["object"]["sha"])
tag = gh("POST", "repos/%s/git/refs" % REPO, {
    "ref": "refs/tags/apps/firewall.eda.labs/v1.2.9",
    "sha": commit["sha"],
})
print("tag", tag.get("ref", tag))

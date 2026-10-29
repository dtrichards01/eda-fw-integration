#!/usr/bin/env python3
"""Push the local catalog commit that git push could not send."""
import base64
import json
import pathlib
import subprocess

REPO = "dtrichards01/private-catalog-eda"
ROOT = pathlib.Path("/tmp/fw-catalog-pub")


def git(*args):
    result = subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True, text=True)
    return result.stdout.strip()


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


parent = git("rev-parse", "origin/main")
head = git("rev-parse", "HEAD")
message = git("log", "-1", "--format=%s")
files = [line for line in git("diff", "--name-only", "origin/main", "HEAD").splitlines() if line]
if not files:
    raise SystemExit("no files to publish")
parent_commit = gh("GET", "repos/%s/git/commits/%s" % (REPO, parent))
items = []
for rel in files:
    raw = (ROOT / rel).read_bytes()
    blob = gh("POST", "repos/%s/git/blobs" % REPO, {
        "content": base64.b64encode(raw).decode(),
        "encoding": "base64",
    })
    items.append({"path": rel, "mode": "100644", "type": "blob", "sha": blob["sha"]})
tree = gh("POST", "repos/%s/git/trees" % REPO, {
    "base_tree": parent_commit["tree"]["sha"],
    "tree": items,
})
commit = gh("POST", "repos/%s/git/commits" % REPO, {
    "message": message,
    "tree": tree["sha"],
    "parents": [parent],
})
ref = gh("PATCH", "repos/%s/git/refs/heads/main" % REPO, {"sha": commit["sha"]})
print("main", ref["object"]["sha"])
tag_name = ""
for line in git("tag", "--points-at", "HEAD").splitlines():
    if line.startswith("apps/firewall.eda.labs/"):
        tag_name = line
        break
if tag_name:
    tag = gh("POST", "repos/%s/git/refs" % REPO, {
        "ref": "refs/tags/" + tag_name,
        "sha": commit["sha"],
    })
    print("tag", tag.get("ref", tag))
print("local", head)

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
python3 - "$KEY" << 'PY'
import json, os, subprocess, sys, base64
key = sys.argv[1]
helper = "/mnt/c/Program Files/Docker/Docker/resources/bin/docker-credential-desktop.exe"
proc = subprocess.run([helper, "get"], input=b"ghcr.io\n", capture_output=True)
if proc.returncode != 0:
    raise SystemExit("credential helper failed")
doc = json.loads(proc.stdout)
user = doc["Username"]
token = doc["Secret"]
auth = base64.b64encode(f"{user}:{token}".encode()).decode()
dockerconfig = json.dumps({"auths": {"ghcr.io": {"username": user, "password": token, "auth": auth}}})
manifest = {
    "apiVersion": "v1",
    "kind": "Secret",
    "metadata": {"name": "ghcr-dtrichards01", "namespace": "eda-system"},
    "type": "kubernetes.io/dockerconfigjson",
    "stringData": {".dockerconfigjson": dockerconfig},
}
raw = json.dumps(manifest).encode()
print("user", user)
print("secret-manifest-bytes", len(raw))
apply = subprocess.run(
    ["ssh", "-i", key, "-o", "StrictHostKeyChecking=accept-new", "nokia@100.124.186.51",
     "kubectl apply -f -"],
    input=raw,
    capture_output=True,
)
sys.stdout.buffer.write(apply.stdout)
if apply.returncode != 0:
    sys.stderr.buffer.write(apply.stderr)
    raise SystemExit(apply.returncode)
patch = subprocess.run(
    ["ssh", "-i", key, "-o", "StrictHostKeyChecking=accept-new", "nokia@100.124.186.51", "bash -s"],
    input=b"""
set -eu
kubectl -n eda-system patch deploy eda-fwstatus --type=json -p '[{"op":"replace","path":"/spec/template/spec/imagePullSecrets","value":[{"name":"ghcr-dtrichards01"}]}]'
kubectl -n eda-system delete pod -l app=eda-fwstatus --force --grace-period=0 >/dev/null
kubectl -n eda-system rollout status deploy/eda-fwstatus --timeout=120s
kubectl -n eda-system get pods -l app=eda-fwstatus
""",
    capture_output=True,
)
sys.stdout.buffer.write(patch.stdout)
if patch.returncode != 0:
    sys.stderr.buffer.write(patch.stderr)
    raise SystemExit(patch.returncode)
PY

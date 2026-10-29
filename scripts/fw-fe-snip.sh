#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K -n eda-system exec -i deploy/eda-api -- python3 - << 'PY'
import re
for path in ("/app/views/assets/index-Dj3rBqf7.js", "/app/views/assets/Main-Dkx9IDGu.js"):
    data = open(path, encoding="utf-8", errors="ignore").read()
    print("FILE", path, "len", len(data))
    for m in re.finditer(r".{0,120}operationalState.{0,160}", data):
        s = m.group(0).replace("\n", " ")
        if "icon" in s.lower() or "Up" in s or "format" in s or "status" in s.lower():
            print(s[:280])
            print("---")
PY
REMOTE

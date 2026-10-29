#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K get crd defaultrouters.routing.eda.nokia.com -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
props=d["spec"]["versions"][0]["schema"]["openAPIV3Schema"]["properties"]["spec"]["properties"]
req=d["spec"]["versions"][0]["schema"]["openAPIV3Schema"]["properties"]["spec"].get("required")
print("required", req)
for k in ("description","node","routerID","bgp"):
    print(k, "present" if k in props else "absent")
'
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K get crd virtualnetworks.services.eda.nokia.com -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
schema=d["spec"]["versions"][0]["schema"]["openAPIV3Schema"]
st=schema["properties"]["status"]["properties"].get("operationalState")
print("status.operationalState")
print(json.dumps(st, indent=2)[:2000])
print("--- root x-eda ---")
print(json.dumps(schema.get("x-eda-nokia-com"), indent=2)[:2000])
cols=d["spec"]["versions"][0].get("additionalPrinterColumns")
print("--- columns ---")
print(json.dumps(cols, indent=2)[:1500])
'
REMOTE

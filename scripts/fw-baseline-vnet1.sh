#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- vnet-1 spec --"
$K -n clab-srl-leaf-spine-dcgw get virtualnetwork.services.eda.nokia.com vnet-1 -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
s=d["spec"]
print(json.dumps({"routers":s.get("routers"),"irbInterfaces":s.get("irbInterfaces"),"protocols":s.get("protocols")}, indent=1)[:4000])
'
echo "-- tx 3925 --"
$K -n eda-system get transactionresult.core.eda.nokia.com transaction-000003925 -o jsonpath="{.spec.result}{\" \"}{.spec.applicationErrors[*].errors}{\"\\n\"}{.spec.inputResources[*].gvk}{\" \"}{.spec.inputResources[*].name}{\"\\n\"}"
echo "-- tx 3923 --"
$K -n eda-system get transactionresult.core.eda.nokia.com transaction-000003923 -o jsonpath="{.spec.result}{\" \"}{.spec.inputResources[*].name}{\"\\n\"}"
echo "-- tx 3922 --"
$K -n eda-system get transactionresult.core.eda.nokia.com transaction-000003922 -o jsonpath="{.spec.result}{\" \"}{.spec.applicationErrors[*].errors}{\"\\n\"}{.spec.inputResources[*].name}{\"\\n\"}"
REMOTE

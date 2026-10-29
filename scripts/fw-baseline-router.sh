#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "-- routers --"
$K -n clab-pan-d3l get routers.services.eda.nokia.com -o custom-columns=NAME:.metadata.name,TYPE:.spec.type,STATE:.status.operationalState,FAIL:.metadata.annotations.core\\.eda\\.nokia\\.com/failed-transaction
echo "-- fortigate router spec --"
$K -n clab-pan-d3l get router.services.eda.nokia.com fortigate -o jsonpath='{.spec}' ; echo
echo "-- palo router spec --"
$K -n clab-pan-d3l get router.services.eda.nokia.com palo-alto -o jsonpath='{.spec}' ; echo
echo "-- explain routers --"
$K explain virtualnetwork.spec.routers | head -n 40
echo "-- failed anns --"
$K -n clab-pan-d3l get virtualnetworks.services.eda.nokia.com,routers.services.eda.nokia.com,interfaces.interfaces.eda.nokia.com,bgppeers.protocols.eda.nokia.com,irbinterfaces.services.eda.nokia.com,firewalls.firewall.eda.labs,firewallinterfaces.firewall.eda.labs -o json | python3 -c '
import json,sys
d=json.load(sys.stdin)
for i in d["items"]:
    ann=i["metadata"].get("annotations") or {}
    if "core.eda.nokia.com/failed-transaction" in ann:
        print(i["kind"], i["metadata"]["name"], "tx", ann["core.eda.nokia.com/failed-transaction"])
'
REMOTE

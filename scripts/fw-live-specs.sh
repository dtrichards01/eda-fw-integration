#!/bin/bash
# Read only. Firewall and FirewallInterface specs in clab-pan-d3l, without secrets.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
for kind in firewalls.firewall.eda.labs firewallinterfaces.firewall.eda.labs; do
  $K -n clab-pan-d3l get "$kind" -o json < /dev/null | python3 -c '
import json, sys
for item in json.load(sys.stdin)["items"]:
    meta = item["metadata"]
    print(item["kind"], meta["name"], "finalizers", meta.get("finalizers"))
    print("  spec", json.dumps(item["spec"], sort_keys=True))
    print("  state", (item.get("status") or {}).get("operationalState"), (item.get("status") or {}).get("message"))
'
done
$K -n eda-system get deploy eda-fwstatus -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}' < /dev/null
$K get clusterrole eda-fwstatus -o jsonpath='{.metadata.labels}{"\n"}{.metadata.annotations}{"\n"}' < /dev/null
$K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.spec.apps[0].version.value} {.status.result}{"\n"}' < /dev/null
REMOTE

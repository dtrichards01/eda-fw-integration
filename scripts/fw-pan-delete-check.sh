#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
echo "=== interfaces ==="
$K -n clab-pan-d3l get firewallinterfaces.firewall.eda.labs -o custom-columns=NAME:.metadata.name,FW:.spec.firewall,NIC:.spec.name,TENANT:.spec.tenant,ADDR:.spec.address,ZONE:.spec.zone,CFG:.spec.configureFirewall,BGP:.spec.bgp.mode,DEL:.metadata.deletionTimestamp,FIN:.metadata.finalizers --ignore-not-found
echo "=== palo-alto annotation ==="
$K -n clab-pan-d3l get firewall.firewall.eda.labs palo-alto -o jsonpath='{.metadata.annotations.firewall\.eda\.labs/vendor-pushed}{"\n"}' 2>/dev/null || echo "firewall palo-alto absent"
echo "=== collector ==="
$K -n eda-system logs deploy/eda-fwstatus --since=30m | awk 'BEGIN{IGNORECASE=1} /palo-alto|withdraw|finalizer|pushed|BGP apply|API apply/{print}' | tail -n 40
REMOTE

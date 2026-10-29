#!/bin/bash
# Read only. BridgeDomain and default BGP schema fields, and collector RBAC.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
for crd in bridgedomains.services.eda.nokia.com defaultbgpgroups.protocols.eda.nokia.com defaultbgppeers.protocols.eda.nokia.com defaultinterfaces.routing.eda.nokia.com virtualnetworks.services.eda.nokia.com; do
  $K get crd "$crd" -o json < /dev/null | python3 -c '
import json, sys
crd = json.load(sys.stdin)
name = crd["metadata"]["name"]
for ver in crd["spec"]["versions"]:
    props = ver["schema"]["openAPIV3Schema"]["properties"]
    spec = props.get("spec", {}).get("properties", {})
    status = props.get("status", {}).get("properties", {})
    print(name, ver["name"], "served", ver.get("served"))
    print("  spec:", ", ".join(sorted(spec)))
    print("  status:", ", ".join(sorted(status)))
    for key in ("l2VPNEVPN", "ipv4Unicast", "ipv6Unicast", "bridgeDomains"):
        if key in spec:
            sub = spec[key].get("properties") or spec[key].get("items", {}).get("properties", {})
            print("  ", key, ":", ", ".join(sorted(sub)))
            if key == "bridgeDomains":
                inner = sub.get("spec", {}).get("properties", {})
                print("     bd spec:", ", ".join(sorted(inner)))
'
done
echo "-- collector RBAC --"
$K get clusterrolebinding -o json < /dev/null | python3 -c '
import json, sys
for item in json.load(sys.stdin)["items"]:
    for s in item.get("subjects") or []:
        if "fwstatus" in (s.get("name") or ""):
            print(item["metadata"]["name"], item["roleRef"]["name"])
'
$K get clusterrole -o json < /dev/null | python3 -c '
import json, sys
for item in json.load(sys.stdin)["items"]:
    if "fwstatus" in item["metadata"]["name"]:
        print(item["metadata"]["name"])
        for rule in item.get("rules") or []:
            print("  ", rule.get("apiGroups"), rule.get("resources"), rule.get("verbs"))
'
REMOTE

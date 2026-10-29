#!/bin/bash
# Read-only: POST the merged autocomplete entries to EDA as the UI would.
# Tokens stay in shell variables and are never printed.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
EDA=https://100.124.186.55
KC=$EDA/core/httpproxy/v1/keycloak
echo "-- keycloak secret keys"
$K -n eda-system get secret keycloak-admin-secret -o json | python3 -c 'import json,sys; print(list(json.load(sys.stdin)["data"].keys()))'
KCU=$($K -n eda-system get secret keycloak-admin-secret -o jsonpath='{.data.username}' | base64 -d)
KCP=$($K -n eda-system get secret keycloak-admin-secret -o jsonpath='{.data.password}' | base64 -d)
ADM=$(curl -sk "$KC/realms/master/protocol/openid-connect/token" \
  --data-urlencode grant_type=password --data-urlencode client_id=admin-cli \
  --data-urlencode "username=$KCU" --data-urlencode "password=$KCP" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token",""))')
[ -n "$ADM" ] || { echo "keycloak admin login failed"; exit 1; }
CID=$(curl -sk -H "Authorization: Bearer $ADM" "$KC/admin/realms/eda/clients?clientId=eda" | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["id"])')
CSEC=$(curl -sk -H "Authorization: Bearer $ADM" "$KC/admin/realms/eda/clients/$CID/client-secret" | python3 -c 'import json,sys; print(json.load(sys.stdin)["value"])')
TOK=$(curl -sk "$KC/realms/eda/protocol/openid-connect/token" \
  --data-urlencode grant_type=password --data-urlencode client_id=eda \
  --data-urlencode "client_secret=$CSEC" --data-urlencode scope=openid \
  --data-urlencode username=admin --data-urlencode password=admin | python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token",""))')
[ -n "$TOK" ] || { echo "eda admin login failed"; exit 1; }
INV=.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewallinventory
ac() {
  echo "-- $1"
  curl -sk -H "Authorization: Bearer $TOK" -H 'Content-Type: application/json' \
    "$EDA/core/autocomplete/v1/query" -d "$2" | python3 -c 'import json,sys; d=json.load(sys.stdin); print([c["completion"] for c in d.get("completions",[])] or d)'
}
inv() {
  ac "$2 of $1" '{"value":"","limit":20,"namespace":"clab-pan-d3l","details":{"type":"query","table":"'$INV'","field":"spec.value","where":"spec.firewall = \"'$1'\" AND spec.type = \"'$2'\""}}'
}
inv palo-alto port
inv palo-alto tenant
inv fortigate port
inv fortigate-2 tenant
sleep 50
echo "-- health via EQL"
$K -n eda-system exec deploy/eda-toolbox -- timeout 20 edactl -n clab-pan-d3l query -o json \
  '.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall fields [ name, status.health, status.healthReason ]' | tr -d '\n' | tr -s ' '; echo
REMOTE

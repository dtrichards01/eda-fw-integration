#!/bin/bash
# Read-only: does the EDA API serve the Firewall Interface visible-if and condition hints.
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
code=$(curl -sk -o /tmp/fwoas.json -w "%{http_code}" -H "Authorization: Bearer $TOK" "$EDA/openapi/v3/apps/firewall.eda.labs/v1alpha1")
echo "openapi $code"
python3 - << 'PY'
import json
d = json.load(open("/tmp/fwoas.json"))
def find(o):
    if isinstance(o, dict):
        p = o.get("properties", {})
        if "attachment" in p and "advanced" in p and "bgp" in p:
            return p
        for v in o.values():
            r = find(v)
            if r:
                return r
    elif isinstance(o, list):
        for v in o:
            r = find(v)
            if r:
                return r
p = find(d)
for name in ("attachment", "bgp", "advanced"):
    print(name, json.dumps((p or {}).get(name, {}).get("x-eda-nokia-com"))[:240])
PY
rm -f /tmp/fwoas.json
REMOTE

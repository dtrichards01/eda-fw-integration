#!/bin/bash
# Read-only: what the EDA API serves the UI for firewall.eda.labs.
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
get() { curl -sk -o /tmp/fwnav.json -w "%{http_code}" -H "Authorization: Bearer $TOK" "$EDA$1"; }
echo "-- /apps: $(get /apps)"
python3 - << 'PY'
import json
try:
    d = json.load(open("/tmp/fwnav.json"))
except Exception as e:
    print("not json", open("/tmp/fwnav.json").read()[:300]); raise SystemExit
items = d if isinstance(d, list) else d.get("items") or d.get("apps") or []
names = [i.get("name") or i.get("group") or str(i)[:60] for i in items] if isinstance(items, list) else list(d)[:40]
print(len(names), "apps;", "firewall present:", any("firewall" in str(n) for n in names))
for i in (items if isinstance(items, list) else []):
    if "firewall" in json.dumps(i):
        print(json.dumps(i)[:1200])
PY
echo "-- /openapi/v3/apps/firewall.eda.labs/v1alpha1: $(get /openapi/v3/apps/firewall.eda.labs/v1alpha1)"
head -c 1500 /tmp/fwnav.json; echo
for g in services.eda.nokia.com/v2 discord.eda.nokia.com/v1alpha1; do
  echo "-- /openapi/v3/apps/$g: $(get /openapi/v3/apps/$g)"
done
echo "-- api error logs (non-access)"
for d in eda-api; do
  $K -n eda-system logs deploy/$d --since=3h 2>/dev/null | grep -v '"logger":"access"' | grep -i -E "openapi|oas|firewall|schema" | tail -8 | cut -c1-700
done
echo "-- /apps/firewall.eda.labs/v1alpha1/namespaces/clab-pan-d3l/firewalls: $(get /apps/firewall.eda.labs/v1alpha1/namespaces/clab-pan-d3l/firewalls)"
python3 -c 'import json; d=json.load(open("/tmp/fwnav.json")); print(len(d.get("items",[])) if isinstance(d,dict) else d)' 2>&1 | head -3
rm -f /tmp/fwnav.json
echo "-- api server log lines mentioning firewall (last 2h)"
for d in eda-api eda-apps eda-appstore; do
  $K -n eda-system logs deploy/$d --since=2h 2>/dev/null | grep -i firewall | grep -i -E "err|fail|warn|invalid" | tail -5 | cut -c1-400
done
REMOTE

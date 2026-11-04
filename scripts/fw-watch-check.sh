#!/bin/bash
# WATCH demo check, read-only: report steering, Configlet, leaf PBF, path RED -> host2, PAN sessions.
set -u
KEY=/tmp/k0r4_key14
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"; chmod 600 "$KEY"; trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new -o BatchMode=yes nokia@100.124.186.51 'bash -s' << 'REMOTE'
K="kubectl --context admin@eda-compute-cluster"
NS=clab-srl-leaf-spine-dcgw
echo "=== report ==="
$K -n $NS get firewallpolicyreport palo-alto -o json | python3 -c '
import json, sys
r = json.load(sys.stdin); s = r["spec"]; st = r.get("status") or {}
print("health", s.get("sourceHealth"), "generation", s.get("generation"), "rev", s["snapshot"].get("policyRevision"),
      "steered", s["summary"].get("steered"), "hash", (s.get("derived") or {}).get("hash"))
print("status", {k: st.get(k) for k in ("generation", "derivedHash", "steered", "policy", "entries")})
for row in (s.get("derived") or {}).get("steering") or []:
    print(" ", row["rule"], row["state"], row.get("router"), row.get("nextHop"), row["source"].get("prefix"), "->", row["destination"].get("prefix"), row.get("reasons") or "")
print("reasons", s.get("reasons"))
'
echo "=== configlets ==="
$K -n $NS get configlets.config.eda.nokia.com 2>&1
echo "=== recent failed transactions ==="
$K -n eda-system exec deploy/eda-toolbox -- edactl transaction 2>/dev/null | tail -6
LEAF=$(docker ps --format '{{.Names}}' | grep -E 'srl-leaf-1$' | head -1)
echo "=== $LEAF policy-forwarding ==="
docker exec "$LEAF" sr_cli -d "info from running network-instance fw-pan-inside-vrf policy-forwarding" 2>&1 | head -40
echo "=== path RED -> host2 ==="
docker exec fw-client-pan-inside traceroute -n -w 1 -q 1 -m 5 10.31.13.2 2>&1 | tail -6
docker exec fw-client-pan-inside ping -c 3 -W 1 10.31.13.2 2>&1 | tail -2
docker exec fw-client-pan-inside curl -s -o /dev/null -w "http %{http_code}\n" --max-time 4 http://10.31.13.2/ 2>&1
REMOTE

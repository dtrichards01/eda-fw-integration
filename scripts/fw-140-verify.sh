#!/bin/bash
# v1.4.0 live check: apply the policy source, then read the policy report,
# the source status, and FirewallInterface config state. Read-only after apply.
set -u
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
sed -i 's/\r$//' "$ROOT/firewall/examples/07-policy-source.yaml"
scp -q -i "$SSH" -o StrictHostKeyChecking=accept-new "$ROOT/firewall/examples/07-policy-source.yaml" nokia@100.124.186.51:/tmp/
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "APPLY=${APPLY:-1} bash -s" << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
NS=clab-pan-d3l
if [ "$APPLY" = 1 ]; then
  $K apply -f /tmp/07-policy-source.yaml
fi
for i in $(seq 1 24); do
  if $K -n $NS get firewallpolicyreports.firewall.eda.labs palo-alto-vsys1 >/dev/null 2>&1; then
    echo "report present after ~$((i*10))s"
    break
  fi
  sleep 10
done
sleep 40
echo "== policy report"
$K -n $NS get firewallpolicyreports.firewall.eda.labs palo-alto-vsys1 -o json | python3 -c '
import json,sys
s=json.load(sys.stdin)["spec"]
print("health", s.get("sourceHealth"), "| msg", s.get("message"), "| corr", s.get("correlationId"))
print("snapshot", {k:v for k,v in (s.get("snapshot") or {}).items() if k in ("policyRevision","objectRevision","membershipObservationId","complete","rulesComplete","problems")})
print("reasons", s.get("reasons"))
print("summary", s.get("summary"))
for g in s.get("groups") or []:
    print("group", g.get("addressGroup"), g.get("groupTag"), g.get("reasons"), [ (m.get("address"), m.get("scope") or m.get("state")) for m in g.get("members") or []])
for r in s.get("rules") or []:
    print("rule %2s %-28s %-6s %-14s cand=%-24s %s" % (r.get("position"), r.get("name"), r.get("action"), r.get("classification"), r.get("candidate") or "", ",".join(r.get("reasons") or [])))
'
echo "== source status"
$K -n $NS get firewallpolicysources.firewall.eda.labs palo-alto-vsys1 -o json | python3 -c '
import json,sys
st=json.load(sys.stdin).get("status") or {}
print({k:st.get(k) for k in ("sourceHealth","policyRevision","complete","ruleCount","exported","ngfwRequired","unsupported","message")})
print("rules on status:", len(st.get("rules") or []), "groups:", len(st.get("groups") or []))
'
$K -n $NS get firewallpolicysources.firewall.eda.labs
echo "== interface config state"
for ns in $($K get firewallinterfaces.firewall.eda.labs -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"\n"}{end}' | sort -u); do
  $K -n $ns get firewallinterfaces.firewall.eda.labs -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    st=i.get("status") or {}
    print("%-14s %-22s gen=%s obs=%s %-10s %-11s job=%-5s applied=%s pending=%s %s" % (i["metadata"]["namespace"], i["metadata"]["name"], i["metadata"].get("generation"), st.get("observedGeneration"), st.get("operationalState"), st.get("configState"), st.get("commitJob") or "", st.get("appliedAt") or "", st.get("pendingSince") or "", st.get("configDetail") or ""))
'
done
echo "== collector warnings"
$K -n eda-system logs deploy/eda-fwstatus --since=5m | grep -iE "warn|error|policy" | grep -v "polling firewalls" | tail -15
REMOTE

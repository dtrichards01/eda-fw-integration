#!/bin/bash
# WATCH demo on the lab Palo Alto, through the XML API only.
#   stage: address eda-host2-subnet 10.31.13.0/30, group eda-host2, tag eda-watch, and the untagged
#          intrazone rule EDA-WATCH-RED-HOST2 (inside eda-red -> inside eda-host2, allow) above lab-untagged.
#   on:    add tag eda-watch to the rule.     off: remove it.
# Every mode commits and waits for the job. No secret is printed.
set -eu
MODE=${1:?stage|on|off}
KEY=/tmp/k0r4_key12
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new -o BatchMode=yes nokia@100.124.186.51 "MODE=$MODE bash -s" << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
NS=clab-srl-leaf-spine-dcgw
url=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.url}')
secret=$($K -n "$NS" get firewall.firewall.eda.labs palo-alto -o jsonpath='{.spec.management.secretRef}')
user=$($K -n "$NS" get secret "$secret" -o jsonpath='{.data.username}' | base64 -d)
pass=$($K -n "$NS" get secret "$secret" -o jsonpath='{.data.password}' | base64 -d)
key=$(curl -sk --max-time 20 -G "$url/api/" --data-urlencode "type=keygen" --data-urlencode "user=$user" --data-urlencode "password=$pass" | sed -n 's/.*<key>\(.*\)<\/key>.*/\1/p')
unset pass
[ -n "$key" ] || { echo "keygen failed"; exit 1; }
V="/config/devices/entry[@name='localhost.localdomain']/vsys/entry[@name='vsys1']"
RULE="$V/rulebase/security/rules/entry[@name='EDA-WATCH-RED-HOST2']"
api() { curl -sk --max-time 60 -G "$url/api/" "$@" --data-urlencode "key=$key" | sed 's/<key>[^<]*<\/key>//'; echo; }
cfg() { api --data-urlencode "type=config" "$@"; }
case "$MODE" in
stage)
  cfg --data-urlencode "action=set" --data-urlencode "xpath=$V/address/entry[@name='eda-host2-subnet']" \
    --data-urlencode "element=<ip-netmask>10.31.13.0/30</ip-netmask><description>fw-client-pan-inside-2 routed subnet</description>"
  cfg --data-urlencode "action=set" --data-urlencode "xpath=$V/address-group/entry[@name='eda-host2']" \
    --data-urlencode "element=<static><member>eda-host2-subnet</member></static>"
  cfg --data-urlencode "action=set" --data-urlencode "xpath=$V/tag/entry[@name='eda-watch']" \
    --data-urlencode "element=<color>color6</color><comments>EDA steers this rule's subnets through the firewall (WATCH)</comments>"
  cfg --data-urlencode "action=set" --data-urlencode "xpath=$RULE" \
    --data-urlencode "element=<from><member>inside</member></from><to><member>inside</member></to><source><member>eda-red</member></source><destination><member>eda-host2</member></destination><source-user><member>any</member></source-user><category><member>any</member></category><application><member>any</member></application><service><member>any</member></service><action>allow</action><log-end>yes</log-end><description>WATCH demo: tag eda-watch and commit to steer RED to host2 through this firewall</description>"
  cfg --data-urlencode "action=move" --data-urlencode "xpath=$RULE" --data-urlencode "where=before" --data-urlencode "dst=lab-untagged"
  ;;
on)
  cfg --data-urlencode "action=set" --data-urlencode "xpath=$RULE/tag" --data-urlencode "element=<member>eda-watch</member>"
  ;;
off)
  cfg --data-urlencode "action=delete" --data-urlencode "xpath=$RULE/tag/member[text()='eda-watch']"
  ;;
esac
for attempt in 1 2 3 4 5 6; do
  out=$(api --data-urlencode "type=commit" --data-urlencode "cmd=<commit><description>EDA WATCH demo $MODE</description></commit>")
  job=$(echo "$out" | sed -n 's/.*<job>\([0-9]*\)<\/job>.*/\1/p')
  if [ -n "$job" ]; then break; fi
  if echo "$out" | grep -q "no changes"; then echo "commit: no changes"; break; fi
  echo "commit attempt $attempt: $(echo "$out" | head -c 300)"
  sleep 15
done
if [ -n "${job:-}" ]; then
  for i in $(seq 1 40); do
    s=$(api --data-urlencode "type=op" --data-urlencode "cmd=<show><jobs><id>$job</id></jobs></show>")
    st=$(echo "$s" | sed -n 's/.*<status>\([A-Z]*\)<\/status>.*/\1/p')
    res=$(echo "$s" | sed -n 's/.*<result>\([A-Z]*\)<\/result>.*/\1/p')
    if [ "$st" = "FIN" ]; then echo "commit job $job $res"; break; fi
    sleep 5
  done
fi
echo "=== rule now ==="
api --data-urlencode "type=config" --data-urlencode "action=show" --data-urlencode "xpath=$RULE" | python3 -c '
import sys, re
t = sys.stdin.read()
for tag in ("from", "to", "source", "destination", "action", "tag"):
    x = re.search(r"<%s>(.*?)</%s>" % (tag, tag), t, re.S)
    v = ",".join(re.findall(r"<member>([^<]+)</member>", x.group(1))) or x.group(1) if x else "-"
    print(" %s=%s" % (tag, v), end="")
print()
'
unset key
REMOTE

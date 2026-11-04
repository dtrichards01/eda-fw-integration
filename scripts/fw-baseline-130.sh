#!/bin/bash
# Read-only: gate A baseline for the installed firewall app. Unit tests, build references, live state, client paths.
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
perl -pi -e 's/\r+$//' "$ROOT/scripts/fw-test.sh" "$ROOT/scripts/fw-zone-ping.sh"
echo "== unit tests"
bash "$ROOT/scripts/fw-test.sh" 2>&1 | grep -E "^ok|FAIL|passed|failed|exit"
echo "== source"
( cd "$ROOT/firewall" && find api cmd internal intents test -type f \( -name '*.go' -o -name '*.py' \) ! -path '*/__pycache__/*' -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print "source tree sha256 " $1}' )
grep -h "image:" "$ROOT/firewall/manifest.yaml" "$ROOT/firewall/deploy/collector.yaml" | sed 's/^ */  /'
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
K="kubectl --context admin@eda-compute-cluster"
echo "== installed"
$K -n eda-system get manifest firewall.eda.labs -o jsonpath='  app {.spec.image} {.spec.appInfo.appImageDigest}{"\n"}'
$K -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='  appinstaller {.status.result}{"\n"}'
$K -n eda-system get deploy eda-fwstatus -o jsonpath='  collector {.spec.template.spec.containers[0].image} ready {.status.readyReplicas}{"\n"}'
$K -n eda-system get pods -l app=eda-fwstatus -o jsonpath='{range .items[*]}  collector imageID {.status.containerStatuses[0].imageID} restarts {.status.containerStatuses[0].restartCount}{"\n"}{end}'
$K version 2>/dev/null | grep -i server | sed 's/^/  /'
echo "== toponodes"
$K -n clab-pan-d3l get toponodes -o custom-columns=N:.metadata.name,P:.spec.platform,V:.spec.version,SYNC:.status.node-state --no-headers | sed 's/^/  /'
echo "== firewalls"
$K -n clab-pan-d3l get firewalls -o custom-columns=N:.metadata.name,VENDOR:.spec.vendor --no-headers | sed 's/^/  /'
echo "== firewall interfaces"
$K -n clab-pan-d3l get firewallinterfaces -o custom-columns=N:.metadata.name,ADDR:.spec.address,STATE:.status.operationalState,MSG:.status.message --no-headers | sed 's/^/  /'
echo "== zone VNETs"
for v in pan-inside pan-outside fg-inside fg-outside; do
  $K -n clab-pan-d3l get virtualnetworks.services.eda.nokia.com $v -o jsonpath='  {.metadata.name} {.status.operationalState} peers {.status.numBGPPeers} down {.status.numBGPPeersOperDown}{"\n"}'
done
echo "== collector warnings last 10m"
$K -n eda-system logs deploy/eda-fwstatus --since=10m 2>&1 | grep -c '"level":"warn"' | sed 's/^/  count /'
$K -n eda-system logs deploy/eda-fwstatus --since=10m 2>&1 | grep '"level":"warn"' | grep -o '"firewall":"[^"]*","vendor":"[^"]*","err":"[^"]\{0,60\}' | sort | uniq -c | sed 's/^/  /'
REMOTE
bash "$ROOT/scripts/fw-zone-ping.sh" 2>&1 | grep -E "^==|packet loss" | grep -v routes

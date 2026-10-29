#!/bin/bash
# Usage: fw-collector-release.sh v1.3.2
# Build and push only the collector image, then roll it. The app is unchanged.
set -eu
VERSION=$1
export PATH="/home/clab/tools/go/bin:${PATH}"
export GOTOOLCHAIN=local
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
COLLECTOR=ghcr.io/dtrichards01/private-eda-registry/fwstatus:$VERSION
sed -i 's/\r$//' "$ROOT/firewall/deploy/collector.yaml"
grep -q "fwstatus:$VERSION\$" "$ROOT/firewall/deploy/collector.yaml" || { echo "collector.yaml is not $VERSION"; exit 1; }
STAGE=/tmp/fwstatus-image
rm -rf "$STAGE"
mkdir -p "$STAGE"
cd "$ROOT/firewall"
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -o "$STAGE/fwstatus" ./cmd/fwstatus
cp "$ROOT/firewall/cmd/fwstatus/Dockerfile" "$STAGE/Dockerfile"
docker build -q -t "$COLLECTOR" "$STAGE"
docker push -q "$COLLECTOR"
docker image inspect "$COLLECTOR" --format 'collector {{index .RepoDigests 0}}'
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
scp -i "$SSH" -o StrictHostKeyChecking=accept-new "$ROOT/firewall/deploy/collector.yaml" nokia@100.124.186.51:/tmp/
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
K="kubectl --context admin@eda-compute-cluster"
$K apply -f /tmp/collector.yaml
$K -n eda-system rollout status deploy/eda-fwstatus --timeout=180s
REMOTE

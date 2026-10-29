#!/bin/bash
# Build and push the collector image and the firewall app image.
# Does not publish the catalog.
set -eu
export PATH="/home/clab/tools/go/bin:${PATH}"
export GOTOOLCHAIN=local
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
EDABUILDER=/home/clab/tools/edabuilder-v26.8.1-linux-amd64
VERSION=${VERSION:-v1.3.10}
APP=ghcr.io/dtrichards01/private-eda-registry/firewall:$VERSION
COLLECTOR=ghcr.io/dtrichards01/private-eda-registry/fwstatus:$VERSION
if ! grep -q "firewall:$VERSION\$" "$ROOT/firewall/manifest.yaml"; then
  echo "manifest image is not $VERSION"
  exit 1
fi
STAGE=/tmp/fwstatus-image
rm -rf "$STAGE"
mkdir -p "$STAGE"
cd "$ROOT/firewall"
echo "building collector binary"
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -o "$STAGE/fwstatus" ./cmd/fwstatus
cp "$ROOT/firewall/cmd/fwstatus/Dockerfile" "$STAGE/Dockerfile"
echo "pushing collector"
docker build -t "$COLLECTOR" "$STAGE"
docker push "$COLLECTOR"
echo "pushing app image $APP"
KEY=/home/clab/.config/edabuilder/keys/default.key
PASS=/home/clab/.config/edabuilder/keys/default.password
if [ ! -f "$PASS" ]; then
  echo "signing password file missing"
  exit 1
fi
export SIGNING_KEY_PASSWORD
SIGNING_KEY_PASSWORD=$(cat "$PASS")
cd "$ROOT"
"$EDABUILDER" build-push --sign --sign-key "$KEY" \
  --app "manifest=firewall/manifest.yaml,context=."
unset SIGNING_KEY_PASSWORD
echo "pushed"
docker image inspect "$COLLECTOR" --format 'collector {{index .RepoDigests 0}}'

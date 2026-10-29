#!/bin/bash
set -eu
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
rm -rf /tmp/fw-catalog-pub
cd "$ROOT"
/tmp/edabuilder-v26.8.1-linux-amd64 publish app \
  https://github.com/dtrichards01/private-catalog-eda.git \
  --app "manifest=firewall/manifest.yaml,context=." \
  --sign-data-dir "$ROOT/.sign" \
  -l /tmp/fw-catalog-pub
echo PUBLISH_OK

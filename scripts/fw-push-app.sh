#!/bin/bash
set -eu
export PATH="/tmp/go1.26.4/bin:${PATH}"
export GOTOOLCHAIN=local
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
cd "$ROOT"
sed -i 's/\r$//' firewall/manifest.yaml firewall/crds/firewall.eda.labs_firewallreports.yaml firewall/openapiv3/eda_oas_firewall.eda.labs_firewallreports.json
KEY=/home/clab/.config/edabuilder/keys/default.key
PASS=/home/clab/.config/edabuilder/keys/default.password
if [ ! -f "$PASS" ]; then
  echo "signing password file missing"
  exit 1
fi
export SIGNING_KEY_PASSWORD
SIGNING_KEY_PASSWORD=$(cat "$PASS")
/tmp/edabuilder-v26.8.1-linux-amd64 build-push --sign --sign-key "$KEY" \
  --app "manifest=firewall/manifest.yaml,context=."
unset SIGNING_KEY_PASSWORD
echo APP_PUSH_OK

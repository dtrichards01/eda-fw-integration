#!/bin/bash
set -eu
find /tmp/fw-catalog-pub -name 'manifest.yaml' | head
echo "--"
grep -n -E 'image:|appImageDigest' $(find /tmp/fw-catalog-pub -path '*firewall*' -name 'manifest.yaml' | head -1)
echo "-- tag --"
gh api repos/dtrichards01/private-catalog-eda/git/ref/tags/apps/firewall.eda.labs/v1.2.1 --jq .object.sha

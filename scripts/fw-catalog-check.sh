#!/bin/bash
set -eu
echo "-- tag --"
gh api "repos/dtrichards01/private-catalog-eda/git/matching-refs/tags/apps/firewall.eda.labs/v1.2.0" --jq '.[] | {ref,sha:.object.sha,type:.object.type}'
echo "-- manifest --"
gh api "repos/dtrichards01/private-catalog-eda/contents/apps/firewall.eda.labs/manifest.yaml?ref=apps/firewall.eda.labs/v1.2.0" --jq .content | base64 -d | awk '/image:|appImageDigest:|name: firewall/'
echo "-- local publish head --"
git -C /tmp/fw-catalog-pub log -1 --oneline
git -C /tmp/fw-catalog-pub status -sb | head -5

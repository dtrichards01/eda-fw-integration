#!/bin/bash
set -eu
echo "-- remote tag --"
gh api repos/dtrichards01/private-catalog-eda/git/ref/tags/apps/firewall.eda.labs/v1.2.2 --jq '{sha:.object.sha,type:.object.type}'
echo "-- catalog manifest --"
gh api "repos/dtrichards01/private-catalog-eda/contents/apps/firewall.eda.labs/manifest.yaml?ref=apps/firewall.eda.labs/v1.2.2" --jq .content | base64 -d | awk '/^  image:|appImageDigest:|title:/'
echo "-- local git --"
git -C /tmp/fw-catalog-pub status -sb | head -5
git -C /tmp/fw-catalog-pub log -1 --oneline

#!/bin/bash
# Usage: fw-publish-logged.sh v1.3.6
# Runs fw-publish.sh with full output in /tmp/fw-publish-run.log and prints
# only the step lines, then the release state.
set -u
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' "$ROOT/scripts/fw-publish.sh" "$ROOT/scripts/fw-release-state.sh"
bash "$ROOT/scripts/fw-publish.sh" "$1" > /tmp/fw-publish-run.log 2>&1
rc=$?
grep -E "PUBLISH_OK|catalog lists|result=|image=|digest=|collector=|rollout|blocked|not v1|exit|error|Error" /tmp/fw-publish-run.log | grep -v -i "layer" | tail -20
echo "publish exit=$rc"
tail -3 /tmp/fw-publish.log
bash "$ROOT/scripts/fw-release-state.sh"

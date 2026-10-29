#!/bin/bash
# Read-only: how the EDK generator renders visibleif and condition into OpenAPI.
E=/mnt/c/Users/darrenri/Projects/edk
grep -rniE "visibleif|visible-if|visibleIf|ui-conditions?\b|\"ui-condition" "$E" --include=*.go --include=*.py --include=*.json 2>/dev/null | grep -v "eda:ui:visibleif=" | cut -c1-300 | head -40
echo "== generated alarmpolicy OAS"
f=$(grep -rl "Override Severity must be set" "$E" 2>/dev/null | grep -v "_types.go" | head -3)
echo "$f"
for x in $f; do grep -n -B8 -A4 "Override Severity must be set" "$x" | cut -c1-300 | head -30; done
grep -n "fw-oas-merge\|ui-" /mnt/c/Users/darrenri/Projects/eda-fw-integration/scripts/fw-oas-merge.py | head -30

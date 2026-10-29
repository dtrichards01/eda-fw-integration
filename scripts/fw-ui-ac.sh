#!/bin/bash
# Read-only: node-filtered interface autocomplete in the installed interfaces app.
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster"
for d in eda-appstore eda-git eda-api; do
  echo "== $d"
  $K -n eda-system exec deploy/$d -- sh -c '
    f=$(find / -name "*interfaces.eda.nokia.com_interfaces*.json" 2>/dev/null | head -1)
    [ -z "$f" ] && f=$(grep -rl "where-expression" / --include=*.json 2>/dev/null | grep -i interface | head -1)
    echo "file=$f"
    [ -n "$f" ] && tr -d "\n" < "$f" | sed "s/  */ /g" | grep -oE "ui-auto-completes\": \[[^]]*\]" | sort -u | head -6
  ' 2>&1 | head -12
done
REMOTE

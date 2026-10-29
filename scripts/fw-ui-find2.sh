#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
for pod in eda-api-8469bb9c-sbw2h eda-fe-69df9b76bc-cdfxw eda-appstore-dc878ddf7-qhkpb; do
  echo "==== $pod ===="
  kubectl -n eda-system exec "$pod" -- sh -c 'find /app /opt /usr/share /eda -name "*virtualnetwork*" -o -name "*oas*" 2>/dev/null | head -30' || true
done
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
POD=eda-ce-cbbcc7996-mwhpc
kubectl -n eda-system exec "$POD" -- sh -c 'ls /app/run/app-publish | head -40'
echo "---- grep autocomplete types ----"
kubectl -n eda-system exec "$POD" -- sh -c 'grep -l "ui-auto-completes" -r /app/run/app-publish --include="*.json" | head -30'
REMOTE

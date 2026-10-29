#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
POD=eda-fe-69df9b76bc-cdfxw
kubectl -n eda-system exec "$POD" -- sh -c 'ls /usr/share/nginx/html /opt /app 2>/dev/null | head -40'
echo "----"
kubectl -n eda-system exec "$POD" -- sh -c 'grep -l "ui-auto-completes" -r /usr/share/nginx/html /opt /app 2>/dev/null | head -20'
REMOTE

#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'curl -k -sS -m 8 -o /dev/null -w "8445 http=%{http_code} time=%{time_total}\n" https://127.0.0.1:8445/ || echo "8445 not answering yet"'

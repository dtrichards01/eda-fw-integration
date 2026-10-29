#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- finalizers --"
kubectl -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.metadata.finalizers}{"\n"}'
echo "-- catalogs --"
kubectl -n eda-system get catalogs.appstore.eda.nokia.com -o custom-columns=NAME:.metadata.name,URL:.spec.url,REF:.status.gitRevision,AGE:.metadata.creationTimestamp
REMOTE

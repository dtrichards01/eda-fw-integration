#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
echo "-- api svc --"
kubectl get apiservices | awk 'NR==1 || /firewall/'
echo "-- roles --"
kubectl get clusterrole,role -A | awk 'NR==1 || /firewall/'
echo "-- api files --"
kubectl -n eda-system exec deploy/eda-api -- sh -c 'find /app /usr/share /opt /var -name index.html -o -name "main*.js" 2>/dev/null | head -20'
REMOTE

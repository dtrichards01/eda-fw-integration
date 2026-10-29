#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system patch deploy eda-fwstatus --type=json -p '[{"op":"replace","path":"/spec/template/spec/imagePullSecrets","value":[{"name":"appstore-eda-apps-registry-image-pull"}]}]'
kubectl -n eda-system rollout status deploy/eda-fwstatus --timeout=90s
kubectl -n eda-system get pods -l app=eda-fwstatus
REMOTE

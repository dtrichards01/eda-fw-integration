#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system exec deploy/eda-api -- sh -c 'curl -sk -o /tmp/oas.json -w "%{http_code}\n" -H "Authorization: Bearer $(cat /var/run/secrets/kubernetes.io/serviceaccount/token)" https://127.0.0.1/openapi/v3/apps/firewall.eda.labs/v1alpha1 || true'
kubectl -n eda-system exec deploy/eda-api -- sh -c 'python3 -c "print(open(\"/tmp/oas.json\").read()[:240])"' 2>/dev/null || kubectl -n eda-system exec deploy/eda-api -- sh -c 'head -c 240 /tmp/oas.json; echo'
echo "-- restart state controller --"
kubectl -n eda-system rollout restart deploy/eda-sc
kubectl -n eda-system rollout status deploy/eda-sc --timeout=120s
REMOTE

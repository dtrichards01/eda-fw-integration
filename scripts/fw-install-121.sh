#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
sed -i 's/\r$//' "$ROOT/firewall/examples/05-install-v1.2.1.yaml"
scp -i "$KEY" -o StrictHostKeyChecking=accept-new \
  "$ROOT/firewall/examples/05-install-v1.2.1.yaml" \
  nokia@100.124.186.51:/tmp/05-install-v1.2.1.yaml
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -eu
kubectl -n eda-system delete appinstaller install-firewall-eda-labs --wait=true
kubectl apply -f /tmp/05-install-v1.2.1.yaml
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  result=$(kubectl -n eda-system get appinstaller install-firewall-eda-labs -o jsonpath='{.status.result}' 2>/dev/null || true)
  echo "result=${result:-pending}"
  if [ "$result" = "Completed" ] || [ "$result" = "Failed" ]; then
    break
  fi
  sleep 10
done
kubectl -n eda-system get manifest firewall.eda.labs -o jsonpath='{.spec.image}{"\n"}{.spec.gitReference}{"\n"}'
REMOTE

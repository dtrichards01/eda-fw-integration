#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "kubectl --context admin@eda-compute-cluster -n eda-system get transactionresult.core.eda.nokia.com transaction-000004150 -o json" > /tmp/tx4150.json
python3 -c "import json; d=json.load(open('/tmp/tx4150.json')); print(json.dumps(d['spec'].get('targetErrors'), indent=1)[:4000])"

#!/bin/bash
# Go and Python unit tests for the firewall app and collector.
set -u
export PATH="/home/clab/tools/go/bin:${PATH}"
export GOTOOLCHAIN=local
ROOT=/mnt/c/Users/darrenri/Projects/eda-fw-integration
cd "$ROOT/firewall"
go vet ./... && go test ./... 2>&1 | tail -15
echo "go exit=${PIPESTATUS[0]}"
cd "$ROOT"
python3 -m pytest -q firewall/test 2>&1 | tail -8
python3 -c 'import json; json.load(open("firewall/openapiv3/eda_oas_firewall.eda.labs_firewallinventories.json")); print("inventory OAS json ok")'
python3 -c 'import yaml; d=yaml.safe_load(open("firewall/crds/firewall.eda.labs_firewallinventories.yaml")); v=d["spec"]["versions"][0]; print("crd status:", list(v["schema"]["openAPIV3Schema"]["properties"]), "subresources:", v.get("subresources"))'

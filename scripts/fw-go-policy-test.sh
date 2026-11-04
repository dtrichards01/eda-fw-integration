#!/bin/bash
# go vet and the policy, collector and store tests, verbose on failure.
export PATH="/home/clab/tools/go/bin:${PATH}"
export GOTOOLCHAIN=local
cd /mnt/c/Users/darrenri/Projects/eda-fw-integration/firewall
go vet ./... || exit 1
go test ./internal/policy/ ./cmd/... ./internal/edkstore/ 2>&1 | grep -vE "^=== RUN|^--- PASS|^PASS$" | tail -80

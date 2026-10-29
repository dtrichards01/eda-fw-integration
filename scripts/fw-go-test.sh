#!/bin/bash
# gofmt, vet, and test the collector.
set -eu
export PATH=$HOME/tools/go/bin:$PATH GOTOOLCHAIN=local
cd /mnt/c/Users/darrenri/Projects/eda-fw-integration/firewall
find cmd internal -name '*.go' -exec perl -pi -e 's/\x0d$//' {} +
unformatted=$(gofmt -l cmd internal)
if [ -n "$unformatted" ]; then
  gofmt -w cmd internal
  echo "gofmt rewrote: $unformatted"
fi
go vet ./cmd/... ./internal/...
go test ./cmd/... ./internal/... 2>&1 | tail -40

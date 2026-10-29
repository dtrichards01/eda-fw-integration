#!/bin/bash
# Generate in a temp copy and list what differs from the repo.
set -eu
SRC=/mnt/c/Users/darrenri/Projects/eda-fw-integration
GEN=/tmp/fw-gen
export PATH=$HOME/tools/go/bin:$PATH GOTOOLCHAIN=local
rm -rf "$GEN"
mkdir -p "$GEN"
(cd "$SRC" && tar --exclude=./.sign --exclude='*/__pycache__' -cf - .) | tar -xf - -C "$GEN"
cp "$SRC"/firewall/api/v1alpha1/*_types.go "$GEN"/firewall/api/v1alpha1/
find "$GEN/firewall/api" -name '*.go' -exec perl -pi -e 's/\x0d$//' {} +
rm -f "$GEN/firewall/api/v1alpha1/zz_generated.deepcopy.go"
ln -sfn /mnt/c/Users/darrenri/Projects/edk /tmp/edk
cd "$GEN"
"$HOME"/tools/edabuilder-v26.8.1-linux-amd64 generate --app "manifest=firewall/manifest.yaml,context=." 2>&1 | tail -8
for f in firewall/crds/*.yaml firewall/openapiv3/*.json firewall/api/v1alpha1/zz_generated.deepcopy.go firewall/api/v1alpha1/pysrc/*.py; do
  if ! cmp -s "$f" "$SRC/$f"; then
    echo "changed $f"
  fi
done

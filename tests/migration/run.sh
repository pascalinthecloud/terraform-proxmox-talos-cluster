#!/usr/bin/env bash
# Tests the upgrade from the last v1 release to the working tree.
set -euo pipefail
cd "$(dirname "$0")/../.."

v1=v1.0.10
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT

git rev-parse -q --verify "refs/tags/$v1" >/dev/null || git fetch -q --depth 1 origin tag "$v1" --no-tags
mkdir "$work/v1" "$work/v2"
git archive "$v1" -- '*.tf' templates | tar x -C "$work/v1"
cp -r ./*.tf modules "$work/v2"
cp tests/migration/*.tf tests/migration/*.hcl "$work"

cd "$work"
unset TF_DATA_DIR
terraform init -backend=false >/dev/null
terraform test

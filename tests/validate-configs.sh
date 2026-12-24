#!/usr/bin/env bash
# Runs the test suite and checks every machine config it renders with talosctl.
set -euo pipefail
cd "$(dirname "$0")/.."

talosctl=${TALOSCTL:-talosctl}
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT

terraform test -json -verbose -filter=tests/cluster.tftest.hcl >"$work/tests.json" || {
  jq -r 'select(."@level" == "error") | ."@message"' "$work/tests.json"
  exit 1
}

jq -r 'select(.type == "test_state")
  | ."@testrun" as $run
  | .test_state.root_module.resources[]
  | select(.type == "talos_machine_configuration")
  | "\($run)_\(.index) \(.values.machine_configuration | @base64)"' "$work/tests.json" |
  while read -r name config; do
    base64 -d <<<"$config" >"$work/$name.yaml"
  done

count=0
for config in "$work"/*.yaml; do
  "$talosctl" validate --mode cloud --strict --config "$config" >"$work/result" 2>&1 || {
    echo "$(basename "$config" .yaml):"
    cat "$work/result"
    exit 1
  }
  count=$((count + 1))
done
((count > 0)) || { echo "No machine configs found"; exit 1; }
echo "$count machine configs are valid"

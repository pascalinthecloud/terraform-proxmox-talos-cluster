#!/usr/bin/env bash
# Tests scripts/upgrade.sh against stand-ins for terraform and talosctl.
# UPGRADE_BASH picks the bash that runs the script.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
passed=0
failed=0

# world NAME CONFIG [STATE]: starts a test with 3 controlplanes and 10 workers on Talos v1.13.5
# and Kubernetes v1.35.1. CONFIG and STATE are jq filters that change the defaults.
world() {
  test_name=$1
  export WORLD=$work/$((passed + failed)) MODULE=module.k8s
  unset FAIL_NODE FAIL_HEALTH HEALTH_ERROR CLUSTERS
  mkdir "$WORLD"
  touch "$WORLD/log"
  jq -n '{schematic: "aaa", kubernetes: "v1.35.1", nodes: ([
      (range(1; 11) | {key: "worker-\(.)", value: {ip: "10.0.0.\(20 + .)"}}),
      (range(1; 4) | {key: "controlplane-\(.)", value: {ip: "10.0.0.\(10 + .)"}})
    ] | map(.value += {version: "v1.13.5", schematic: "aaa", config: "one", kubernetes: "v1.35.1"}) | from_entries)}
    | '"${3:-.}" >"$WORLD/state.json"
  jq -n '{schematic: "aaa", version: "v1.13.5", config: "one", kubernetes: "v1.35.1"} | '"$2" >"$WORLD/config.json"
}

upgrade() {
  code=0
  TERRAFORM=$here/stubs/terraform TALOSCTL=${talosctl:-$here/stubs/talosctl} HEALTH_INTERVAL=0 \
    "${UPGRADE_BASH:-bash}" "$here/../../scripts/upgrade.sh" "$@" >"$WORLD/output" 2>&1 </dev/null || code=$?
}

# expect CODE LOG [TEXT]: compares the exit code and what was done, and looks for a text in the output
expect() {
  local log
  log=$(paste -sd, "$WORLD/log")
  if [[ $code == "$1" && $log == "$2" ]] && grep -qF -- "${3:-}" "$WORLD/output"; then
    passed=$((passed + 1))
    echo "ok    $test_name"
  else
    failed=$((failed + 1))
    echo "FAIL  $test_name"
    printf '  exit code %s, expected %s\n  did       %s\n  expected  %s\n  output should contain: %s\n' "$code" "$1" "$log" "$2" "${3:-}"
    sed 's/^/  | /' "$WORLD/output"
  fi
}

# steps NODE...: the log of upgrading these nodes, with a health check before and after each
steps() {
  local out=health node
  for node in "$@"; do out+=",upgrade $node,health"; done
  echo "$out"
}
controlplanes=(controlplane-1 controlplane-2 controlplane-3)
workers=(worker-1 worker-2 worker-3 worker-4 worker-5 worker-6 worker-7 worker-8 worker-9 worker-10)

world "upgrades controlplanes, then workers, then Kubernetes" '.version = "v1.14.9" | .kubernetes = "v1.36.3"'
upgrade --yes
expect 0 "$(steps "${controlplanes[@]}" "${workers[@]}" kubernetes)" "Upgrade finished"

world "asks talosctl for the health of every node" '.version = "v1.14.9"'
upgrade --yes --health-timeout 42
code=$(grep -c -- '--endpoints 10.0.0.11,10.0.0.12,10.0.0.13 --nodes 10.0.0.11 health --control-plane-nodes 10.0.0.11,10.0.0.12,10.0.0.13 --worker-nodes 10.0.0.21,.*,10.0.0.30 --wait-timeout 42s' "$WORLD/health")
expect 14 "$(steps "${controlplanes[@]}" "${workers[@]}")"

world "upgrades only Kubernetes when only Kubernetes changed" '.kubernetes = "v1.36.3"'
upgrade --yes
expect 0 "$(steps kubernetes)" "Kubernetes v1.35.1 -> v1.36.3"

world "rolls out a new machine config node by node" '.config = "two"' '.nodes |= {"controlplane-1", "worker-1"}'
upgrade --yes
expect 0 "health,configure controlplane-1,health,configure worker-1,health" "worker-1: new machine config"

world "refuses a new machine config together with a new Kubernetes version" '.config = "two" | .kubernetes = "v1.36.3"'
upgrade --yes
expect 1 "" "Set cluster.kubernetes_version back to v1.35.1"

world "does nothing without pending upgrades" '.'
upgrade --yes
expect 0 "" "Nothing to upgrade"

world "changes nothing in a dry run, and needs no talosctl for it" '.version = "v1.14.9"'
talosctl=/missing upgrade --dry-run
expect 0 "" "worker-10: Talos v1.13.5 -> v1.14.9"

world "needs a confirmation" '.version = "v1.14.9"'
upgrade
expect 1 ""

world "stops at a node that fails" '.version = "v1.14.9"'
FAIL_NODE=controlplane-2 upgrade --yes
expect 1 "health,upgrade controlplane-1,health,upgrade controlplane-2" "run kubectl uncordon controlplane-2, then run this script again"

test_name="continues with the failed node"
: >"$WORLD/log"
upgrade --yes
expect 0 "$(steps controlplane-2 controlplane-3 "${workers[@]}")"

world "stops when the cluster is unhealthy after a node" '.version = "v1.14.9"'
FAIL_HEALTH=3 upgrade --yes
expect 1 "health,upgrade controlplane-1,health,upgrade controlplane-2,health" "etcd is not healthy"

world "doesn't start on an unhealthy cluster" '.version = "v1.14.9"'
FAIL_HEALTH=1 upgrade --yes
expect 1 "health" "Fix that before you upgrade"

world "names the nodes that are still cordoned" '.version = "v1.14.9"'
HEALTH_ERROR='waiting for all k8s nodes to report schedulable: some nodes are not schedulable: [worker-1]' FAIL_HEALTH=1 upgrade --yes
expect 1 "health" "run kubectl uncordon for each of them: worker-1"

world "runs the extra health check with the name of the node" '.version = "v1.14.9"' '.nodes |= {"controlplane-1", "worker-1"}'
# shellcheck disable=SC2016 # $NODE and $WORLD are for the health check
upgrade --yes --skip-health --health-cmd 'echo "check $NODE" >>"$WORLD/log"'
expect 0 "check ,upgrade controlplane-1,check controlplane-1,upgrade worker-1,check worker-1"

world "stops when something else changes during the upgrade" '.version = "v1.14.9"'
jq '.other = {"module.controlplane_vms.proxmox_virtual_environment_vm.this[\"controlplane-2\"]": ["delete", "create"]}' "$WORLD/config.json" >"$WORLD/drifted.json"
# shellcheck disable=SC2016 # $NODE and $WORLD are for the health check
upgrade --yes --skip-health --health-cmd '[[ $NODE != controlplane-1 ]] || cp "$WORLD/drifted.json" "$WORLD/config.json"'
expect 1 "upgrade controlplane-1" "delete/create module.k8s.module.controlplane_vms.proxmox_virtual_environment_vm.this"

world "stops when the extra health check keeps failing" '.version = "v1.14.9"'
upgrade --yes --skip-health --health-timeout 0 --health-cmd 'echo storage is degraded; false'
expect 1 "" "storage is degraded"

world "refuses to skip a minor version" '.version = "v1.15.0"'
upgrade --yes
expect 1 "" "would skip minor versions, from v1.13.5 to v1.15.0"

world "refuses to skip a minor version of Kubernetes" '.kubernetes = "v1.37.0"'
upgrade --yes
expect 1 "" "Kubernetes would skip minor versions"

world "refuses a downgrade" '.version = "v1.13.4"'
upgrade --yes
expect 1 "" "would go back from v1.13.5 to v1.13.4"

world "allows a downgrade with --force" '.version = "v1.13.4"' '.nodes |= {"controlplane-1"}'
upgrade --yes --force
expect 0 "$(steps controlplane-1)"

world "registers new extensions before it touches a node" '.version = "v1.14.9" | .schematic = "bbb"' '.nodes |= {"controlplane-1", "worker-1"}'
upgrade --yes
expect 0 "health,register schematic,upgrade controlplane-1,health,upgrade worker-1,health" "controlplane-1: Talos v1.13.5 -> v1.14.9"

world "checks the version again after registering extensions" '.version = "v1.15.0" | .schematic = "bbb"'
upgrade --yes
expect 1 "health,register schematic" "would skip minor versions"

world "refuses to delete a VM" '.version = "v1.14.9" | .other = {"module.worker_vms.proxmox_virtual_environment_vm.this[\"worker-3\"]": ["delete", "create"]}'
upgrade --yes
expect 1 "" "delete/create module.k8s.module.worker_vms.proxmox_virtual_environment_vm.this"

world "refuses other pending changes" '.version = "v1.14.9" | .other = {"module.worker_vms.proxmox_virtual_environment_vm.this[\"worker-3\"]": ["update"]}'
upgrade --yes
expect 1 "" "There are other pending changes"

world "accepts new image files" '.version = "v1.14.9" | .other = {"proxmox_download_file.this[\"pve01\"]": ["delete", "create"]}' '.nodes |= {"controlplane-1"}'
upgrade --yes
expect 0 "$(steps controlplane-1)" "Run terraform apply to finish"

world "refuses a state of module version 1" '.version = "v1.14.9" | .other = {"talos_machine_bootstrap.this": ["forget"]}'
upgrade --yes
expect 1 "" "Follow the migration guide first"

world "refuses a cluster that doesn't exist yet" '.' '.kubernetes = null'
upgrade --yes
expect 1 "" "create module.k8s.talos_cluster.this"

world "asks which cluster to upgrade" '.version = "v1.14.9"'
CLUSTERS=2 upgrade --yes
expect 1 "" "Pick one with --module: module.k8s module.other"

world "upgrades the chosen cluster" '.kubernetes = "v1.36.3"'
CLUSTERS=2 upgrade --yes --module module.k8s
expect 0 "$(steps kubernetes)"

world "works when the module is the root module" '.version = "v1.14.9"' '.nodes |= {"controlplane-1", "worker-1"}'
MODULE='' upgrade --yes
expect 0 "$(steps controlplane-1 worker-1)"

world "passes arguments on to every plan" '.version = "v1.14.9"' '.nodes |= {"controlplane-1"}'
upgrade --yes -- -var-file="my lab.tfvars" -lock=false
code=$(grep -cvxF -- "-input=false | -var-file=my lab.tfvars | -lock=false" "$WORLD/args" || true)
expect 0 "$(steps controlplane-1)"

echo
echo "$passed passed, $failed failed"
[[ $failed == 0 ]]

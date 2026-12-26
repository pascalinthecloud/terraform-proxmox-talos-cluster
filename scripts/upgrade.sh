#!/usr/bin/env bash
#
# Upgrades a cluster node by node: controlplanes first, then workers, then
# Kubernetes. Checks the health of the cluster between nodes and stops at the
# first problem. Run it again to continue where it stopped.
#
# Works with bash 3.2, the version that comes with macOS.
# shellcheck disable=SC2016 # the $variables in single quotes belong to jq
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: upgrade.sh [options] [-- terraform plan arguments]

Raise image.version, image.extensions or cluster.kubernetes_version in your
Terraform code, then run this from the directory where you run terraform.

Options:
  -m, --module ADDRESS   Address of the module, e.g. module.k8s_cluster.
                         Only needed if there are several clusters.
  -n, --dry-run          Show what would be upgraded, change nothing.
  -y, --yes              Don't ask before starting.
      --health-cmd CMD   Extra check after each node, repeated until it succeeds
                         or times out, for example to wait for storage to be
                         healthy. $NODE is the node that was just upgraded.
      --health-timeout S Seconds to wait for each health check (default: 600).
      --skip-health      Don't run talosctl health between nodes.
      --force            Allow downgrades and skipping minor versions.
  -h, --help             Show this help.

Environment:
  TERRAFORM              Terraform or OpenTofu binary (default: terraform)
  TALOSCTL               talosctl binary (default: talosctl)

Example:
  .terraform/modules/k8s_cluster/scripts/upgrade.sh -- -var-file=prod.tfvars
USAGE
}

log() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die() {
  printf '\n\033[1;31mError:\033[0m %s\n' "$*" >&2
  exit 1
}

module=auto
dry_run=false
assume_yes=false
skip_health=false
force=false
health_cmd=
health_timeout=600
tf_args=()

while (($#)); do
  case $1 in
    -m | --module | --health-cmd | --health-timeout)
      [[ $# -ge 2 ]] || die "$1 needs a value"
      case $1 in
        -m | --module) module=$2 ;;
        --health-cmd) health_cmd=$2 ;;
        --health-timeout) health_timeout=$2 ;;
      esac
      shift
      ;;
    -n | --dry-run) dry_run=true ;;
    -y | --yes) assume_yes=true ;;
    --skip-health) skip_health=true ;;
    --force) force=true ;;
    -h | --help)
      usage
      exit 0
      ;;
    --)
      shift
      tf_args=("$@")
      break
      ;;
    *)
      usage >&2
      die "Unknown option: $1"
      ;;
  esac
  shift
done

[[ $health_timeout =~ ^[0-9]+$ ]] || die "--health-timeout must be a number of seconds"

terraform=${TERRAFORM:-terraform}
talosctl=${TALOSCTL:-talosctl}
for tool in "$terraform" jq; do
  command -v "$tool" >/dev/null || die "$tool is not installed"
done
if ! $skip_health && ! $dry_run && ! command -v "$talosctl" >/dev/null; then
  die "$talosctl is not installed. It checks the cluster between nodes. Use --skip-health to go without it."
fi

# Plans and the talosconfig contain secrets. mktemp makes the directory private to this user.
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT

# plan NAME [arguments]: writes $work/NAME.tfplan and $work/NAME.json
plan() {
  local name=$1
  shift
  "$terraform" plan -input=false -out="$work/$name.tfplan" "$@" ${tf_args[@]+"${tf_args[@]}"} >"$work/$name.log" 2>&1 || {
    cat "$work/$name.log" >&2
    die "terraform plan failed"
  }
  "$terraform" show -json "$work/$name.tfplan" >"$work/$name.json" || die "terraform show failed"
}

# query NAME FILTER [jq arguments]: runs a filter on a plan, with these helpers
query() {
  local name=$1 filter=$2
  shift 2
  jq -r --arg module "$module" "$@" '
    def in_module: (.module_address // "") as $m | $module == "" or $m == $module or ($m | startswith($module + "."));
    def tag: (. // "") | split(":") | if length > 1 then last else "unknown" end;
    def changed: .change.actions | any(. != "no-op" and . != "read");
    def destroys: .change.actions | any(. == "delete");
    # A new image reboots the node, and a new config can restart services.
    def rolls: .type == "talos_machine" and changed
      and (.change.before.image != .change.after.image or .change.after_unknown.machine_configuration_hash == true);
    def changes: [.resource_changes[]? | select(in_module and changed)];
    '"$filter" "$work/$name.json"
}

# read_lines TEXT: puts the lines of a text into the array $lines
read_lines() {
  local line
  lines=()
  while IFS= read -r line; do
    if [[ -n $line ]]; then lines+=("$line"); fi
  done <<<"$1"
}

# check_version NAME FROM TO: refuses downgrades and skipped minor versions
check_version() {
  local name=$1 from=${2#v} to=${3#v}
  $force && return
  [[ $from =~ ^[0-9]+\.[0-9]+\.[0-9]+ && $to =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]] || return 0
  local -a a b
  IFS=. read -ra a <<<"${from%%-*}"
  IFS=. read -ra b <<<"${to%%-*}"
  if ((b[0] < a[0] || (b[0] == a[0] && (b[1] < a[1] || (b[1] == a[1] && b[2] < a[2]))))); then
    die "$name would go back from v$from to v$to. Use --force if you really want that."
  fi
  if ((b[0] == a[0] && b[1] > a[1] + 1)); then
    die "$name would skip minor versions, from v$from to v$to. Upgrade one minor version at a time, or use --force."
  fi
}

check_health() {
  local node=$1
  if ! $skip_health; then
    echo "Checking the cluster ..."
    "$talosctl" --talosconfig "$work/talosconfig" --endpoints "$controlplanes" --nodes "${controlplanes%%,*}" health \
      --control-plane-nodes "$controlplanes" ${workers:+--worker-nodes "$workers"} \
      --wait-timeout "${health_timeout}s" >"$work/health.log" 2>&1 || {
      cat "$work/health.log" >&2
      return 1
    }
  fi
  if [[ -n $health_cmd ]]; then
    echo "Waiting for: $health_cmd"
    local deadline=$((SECONDS + health_timeout))
    until NODE=$node bash -c "$health_cmd" >"$work/health.log" 2>&1; do
      ((SECONDS < deadline)) || {
        cat "$work/health.log" >&2
        return 1
      }
      sleep "${HEALTH_INTERVAL:-10}"
    done
  fi
}

# apply_only NAME ADDRESS: applies one resource, after checking that the plan does nothing else
apply_only() {
  local name=$1 address=$2 unexpected
  plan "$name" "-target=$address"
  unexpected=$(query "$name" '[.resource_changes[]? | select(changed)
    | select(.address != $address and .type != "proxmox_download_file" and (.type != "talos_machine" or rolls or destroys))
    | "  \(.change.actions | join("/")) \(.address)"] | .[]' --arg address "$address") || die "Could not read the plan for $address"
  [[ -z $unexpected ]] || die "Upgrading $address would also change:"$'\n'"$unexpected"$'\n'"Apply these changes with terraform first."
  "$terraform" apply -input=false "$work/$name.tfplan"
}

log "Planning"
plan full

if [[ $module == auto ]]; then
  clusters=$(module='' query full '[.resource_changes[]? | select(.type == "talos_cluster" and .name == "this") | .module_address // "root"] | unique | .[]')
  read_lines "$clusters"
  case ${#lines[@]} in
    0) die "Found no cluster of this module here. Run this in the directory where you run terraform." ;;
    1) module=${lines[0]#root} ;;
    *) die "Found several clusters. Pick one with --module: ${lines[*]}" ;;
  esac
fi
prefix=${module:+$module.}
[[ $(query full '[.resource_changes[]? | select(.type == "talos_cluster" and (.module_address // "") == $module)] | length') == 1 ]] ||
  die "Found no cluster at $module"

# read_plan: finds the pending upgrades in the full plan, prints them, and refuses anything else
read_plan() {
  [[ $(query full 'changes | map(select(.change.actions | index("forget"))) | length') == 0 ]] ||
    die "This state still comes from v1 of the module. Follow the migration guide first."

  # Other changes would get mixed into the upgrade of the first node.
  local blockers rolling kubernetes configs node name from to reason
  blockers=$(query full 'changes
    | map(select(.type != "proxmox_download_file" and (.change.actions != ["update"]
        or (.type | IN("talos_machine", "talos_cluster", "talos_image_factory_schematic") | not))))
    | map("  \(.change.actions | join("/")) \(.address)") | .[]')
  [[ -z $blockers ]] || die "There are other pending changes:"$'\n'"$blockers"$'\n'"Apply them with terraform before you raise the versions."

  schematic=$(query full 'changes | map(select(.type == "talos_image_factory_schematic")) | .[].address')
  rolling=$(query full 'changes | map(select(rolls))
    | sort_by([(if .name == "worker" then 1 else 0 end), (.index | split("-") | last | tonumber)])
    | .[] | (.change.before.image | tag) as $from | (.change.after.image | tag) as $to
    | [.address, .index, $from, $to, (if .change.after_unknown.image == true then "unknown"
        elif .change.before.image == .change.after.image then "config"
        elif $from == $to then "extensions" else "version" end)] | @tsv')
  read_lines "$rolling"
  nodes=(${lines[@]+"${lines[@]}"})
  kubernetes=$(query full '.resource_changes[] | select(.address == $address) | [.change.before.kubernetes_version, .change.after.kubernetes_version] | @tsv' --arg address "${prefix}talos_cluster.this")
  IFS=$'\t' read -r k8s_from k8s_to <<<"$kubernetes"

  # Applying a config also brings the Kubernetes version in it to the node, which
  # would bypass the step by step upgrade.
  if [[ $k8s_from != "$k8s_to" ]]; then
    configs=$(query full 'changes
      | map(select(.type == "talos_machine" and .change.after_unknown.machine_configuration_hash == true) | "  \(.address)") | .[]')
    [[ -z $configs ]] || die "The machine config changes together with the Kubernetes version:"$'\n'"$configs"$'\n'"Set cluster.kubernetes_version back to $k8s_from and run this script to roll out the config. Raise the version after that."
  fi

  if ((${#nodes[@]} == 0)) && [[ $k8s_from == "$k8s_to" ]]; then
    log "Nothing to upgrade"
    exit 0
  fi

  log "Upgrade plan"
  for node in ${nodes[@]+"${nodes[@]}"}; do
    IFS=$'\t' read -r _ name from to reason <<<"$node"
    case $reason in
      version) echo "  $name: Talos $from -> $to" ;;
      extensions) echo "  $name: Talos $to with other extensions or kernel arguments" ;;
      unknown) echo "  $name: Talos $from -> new image" ;;
      config) echo "  $name: new machine config" ;;
    esac
    check_version "Talos on $name" "$from" "$to"
  done
  if [[ $k8s_from != "$k8s_to" ]]; then
    echo "  Kubernetes $k8s_from -> $k8s_to"
    check_version Kubernetes "$k8s_from" "$k8s_to"
  fi
  if [[ -n $schematic ]]; then
    echo "  The extensions or kernel arguments changed. The version of the new image is checked after registering them with the image factory."
  fi
}

read_plan
$dry_run && exit 0

if ! $skip_health; then
  query full '.prior_state.values.root_module | [.. | objects | select(.address? == $address)][0].values.talos_config // ""' \
    --arg address "${prefix}data.talos_client_configuration.this" >"$work/talosconfig"
  [[ -s $work/talosconfig && $(wc -w <"$work/talosconfig") -gt 0 ]] || die "Found no talosconfig in the state"
fi
ips() {
  query full '[.prior_state.values.root_module | .. | objects | select(.type? == "talos_machine" and (.name | startswith($role)))
    | select(.address | startswith($prefix + "talos_machine.")) | .values.node] | join(",")' --arg role "$1" --arg prefix "$prefix"
}
controlplanes=$(ips controlplane)
workers=$(ips worker)

if ! $assume_yes; then
  read -rp $'\nStart the upgrade? [y/N] ' answer
  [[ $answer == [yY]* ]] || die "Cancelled"
fi

log "Checking the cluster before the upgrade"
check_health "" || {
  # A node that failed in the last run can still be cordoned, which counts as unhealthy.
  cordoned=$(sed -n 's/.*not schedulable: \[\(.*\)\].*/\1/p' "$work/health.log" | tail -n 1)
  die "The cluster isn't healthy. Fix that before you upgrade.${cordoned:+ These nodes are cordoned, run kubectl uncordon for each of them: $cordoned}"
}

if [[ -n $schematic ]]; then
  log "Registering the new extensions with the image factory"
  apply_only schematic "$schematic" || die "The image factory didn't accept the extensions. No node was changed."
  plan full
  read_plan
fi

done_count=0
for node in ${nodes[@]+"${nodes[@]}"}; do
  IFS=$'\t' read -r address name _ <<<"$node"
  done_count=$((done_count + 1))
  log "[$done_count/${#nodes[@]}] $name"
  apply_only node "$address" ||
    die "$name failed, so the other nodes were left alone. Fix the cause and run kubectl uncordon $name, then run this script again to continue."
  check_health "$name" ||
    die "The cluster isn't healthy after upgrading $name, so the other nodes were left alone. Run this script again to continue."
done

if [[ $k8s_from != "$k8s_to" ]]; then
  log "Kubernetes $k8s_from -> $k8s_to"
  apply_only kubernetes "${prefix}talos_cluster.this" || die "The Kubernetes upgrade failed. Run this script again to continue."
  check_health "" || die "The cluster isn't healthy after the Kubernetes upgrade."
fi

log "Checking for remaining changes"
plan full
remaining=$(query full 'changes | map("  \(.change.actions | join("/")) \(.address)") | .[]')
if [[ -n $remaining ]]; then
  echo "$remaining"
  echo "These don't upgrade anything. Run terraform apply to finish."
fi
log "Upgrade finished"

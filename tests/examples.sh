#!/usr/bin/env bash
# Plans every example against the working tree instead of the released module.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
unset TF_DATA_DIR

mkdir "$work/module"
cp -r "$root"/*.tf "$root/modules" "$work/module"

for example in "$root"/examples/*/; do
  name=$(basename "$example")
  mkdir "$work/$name"
  sed -E 's#"git::https://[^"]+/terraform-proxmox-talos-cluster\.git\?ref=[^"]+"#"../module"#' "$example/main.tf" >"$work/$name/main.tf"
  grep -q '"../module"' "$work/$name/main.tf"

  # Mocks replace Proxmox, the nodes and the image factory. Planning also checks the variable validations.
  extensions=$(sed -nE 's/^ *extensions *= *\[(.*)\]$/\1/p' "$work/$name/main.tf" |
    sed -E 's#"([^"]+)"#{ name = "siderolabs/\1", author = "", description = "", digest = "", ref = "" }#g')
  cat >"$work/$name/example.tftest.hcl" <<HCL
mock_provider "proxmox" {}
mock_provider "talos" {
  override_during = plan
  mock_data "talos_image_factory_extensions_versions" {
    defaults = { extensions_info = [$extensions] }
  }
}
mock_provider "http" {}
variables {
  proxmox_api_token = "user@pve!token=00000000-0000-0000-0000-000000000000"
}
run "plan" {
  command = plan
}
HCL
  echo "== $name"
  (cd "$work/$name" && terraform init -backend=false >/dev/null && terraform test)
done

# Applies the last v1 release and then this version to the same state. The
# mocked VM IDs tell which version created a VM.
mock_provider "proxmox" {
  alias = "v1"
  mock_resource "proxmox_virtual_environment_vm" {
    defaults = { id = "created-by-v1" }
  }
  mock_resource "proxmox_virtual_environment_download_file" {
    defaults = { id = "local:iso/talos.img" }
  }
}
mock_provider "proxmox" {
  alias = "v2"
  mock_resource "proxmox_virtual_environment_vm" {
    defaults = { id = "created-by-v2" }
  }
  mock_resource "proxmox_download_file" {
    defaults = { id = "local:import/talos.qcow2" }
  }
}
mock_provider "http" {
  mock_data "http" {
    defaults = { status_code = 200 }
  }
}
provider "talos" {}

override_data {
  target = data.talos_image_factory_extensions_versions.this
  values = { extensions_info = [{ name = "siderolabs/qemu-guest-agent", author = "", description = "", digest = "", ref = "" }] }
}
override_resource {
  target = talos_image_factory_schematic.this
  values = { id = "ce4c980550dd2ab1b17bbf2b08801c7eb59418eafe8f279833297925d67c7515" }
}
override_resource {
  target = talos_machine_configuration_apply.controlplane
}
override_resource {
  target = talos_machine_configuration_apply.worker
}
override_resource {
  target = talos_machine_bootstrap.this
}
override_resource {
  target = talos_machine.controlplane_1
}
override_resource {
  target = talos_machine.controlplane_2
}
override_resource {
  target = talos_machine.controlplane_3
}
override_resource {
  target = talos_machine.controlplane_4
}
override_resource {
  target = talos_machine.controlplane_5
}
override_resource {
  target = talos_machine.worker
}
override_resource {
  target = talos_cluster.this
}
override_resource {
  target = talos_cluster_kubeconfig.this
  values = {
    kubeconfig_raw = "kubeconfig"
    kubernetes_client_configuration = {
      host               = "https://10.10.100.19:6443"
      ca_certificate     = "Y2E="
      client_certificate = "Y2VydA=="
      client_key         = "a2V5"
    }
  }
}

variables {
  cluster = { name = "lab", node = "pve01", datastore = "local-lvm", vm_base_id = 700, config_contract = "v1.12", kubernetes_version = "v1.36.3" }
  image   = { version = "v1.14.9", extensions = ["qemu-guest-agent"] }
  network = { cidr = "10.10.100.0/24", gateway = "10.10.100.1", dns_servers = ["1.1.1.1"], vlan_id = 1100 }
  controlplane = {
    count     = 3
    specs     = { cpu = 2, memory = 4096, disk = 50 }
    overrides = {}
  }
  worker = {
    count     = 2
    specs     = { cpu = 2, memory = 4096, disk = 50 }
    overrides = {}
  }
}

run "v1" {
  state_key = "cluster"
  module {
    source = "./v1"
  }
  providers = {
    proxmox = proxmox.v1
    talos   = talos
    http    = http
  }
}

run "v2" {
  state_key = "cluster"
  module {
    source = "./v2"
  }
  providers = {
    proxmox = proxmox.v2
    talos   = talos
    http    = http
  }
  assert {
    condition     = alltrue([for vm in merge(module.controlplane_vms.vms, module.worker_vms.vms) : vm.id == "created-by-v1"])
    error_message = "The migration must not recreate a VM."
  }
  assert {
    condition     = output.talosconfig == run.v1.talosconfig
    error_message = "The migration must keep the cluster secrets."
  }
  assert {
    condition     = output.cluster_endpoint == run.v1.cluster_endpoint
    error_message = "The migration must keep the cluster endpoint."
  }
}

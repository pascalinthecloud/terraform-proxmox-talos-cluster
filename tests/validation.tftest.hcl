# Mistakes that have to be caught before anything changes.
mock_provider "proxmox" {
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
  cluster = { name = "lab", node = "pve01", datastore = "local-lvm", vm_base_id = 700, kubernetes_version = "v1.36.3" }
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

run "duplicate_vm_id" {
  command = plan
  variables {
    controlplane = { count = 1, specs = { cpu = 2, memory = 4096, disk = 50 }, overrides = { "controlplane-1" = { vm_id = 710 } } }
  }
  expect_failures = [talos_machine_secrets.this]
}

run "node_uses_virtual_ip" {
  command = plan
  variables {
    worker = { count = 1, specs = { cpu = 2, memory = 4096, disk = 50 }, overrides = { "worker-1" = { network = { ip_address = "10.10.100.19", cidr = "10.10.100.0/24", gateway = "10.10.100.1" } } } }
  }
  expect_failures = [talos_machine_secrets.this]
}

run "contract_newer_than_talos" {
  command = plan
  variables {
    cluster = { name = "lab", node = "pve01", datastore = "local-lvm", vm_base_id = 700, kubernetes_version = "v1.36.3", config_contract = "v1.13" }
    image   = { version = "v1.12.7", extensions = ["qemu-guest-agent"] }
  }
  expect_failures = [talos_machine_secrets.this]
}

run "secure_boot_needs_talos_1_14" {
  command = plan
  variables {
    security = { secure_boot = true }
    image    = { version = "v1.13.14", extensions = ["qemu-guest-agent"] }
  }
  expect_failures = [talos_machine_secrets.this]
}

run "unknown_extension" {
  command = plan
  variables {
    image = { version = "v1.14.9", extensions = ["qemu-guest-agnet"] }
  }
  expect_failures = [data.talos_image_factory_extensions_versions.this]
}

run "unsupported_contract" {
  command = plan
  variables {
    cluster = { name = "lab", node = "pve01", datastore = "local-lvm", vm_base_id = 700, kubernetes_version = "v1.36.3", config_contract = "v1.14" }
  }
  expect_failures = [var.cluster]
}

run "talos_too_old" {
  command = plan
  variables {
    image = { version = "v1.11.6", extensions = ["qemu-guest-agent"] }
  }
  expect_failures = [var.image]
}

run "no_controlplane" {
  command = plan
  variables {
    controlplane = { count = 0, specs = { cpu = 2, memory = 4096, disk = 50 }, overrides = {} }
  }
  expect_failures = [var.controlplane]
}

run "override_without_node" {
  command = plan
  variables {
    worker = { count = 2, specs = { cpu = 2, memory = 4096, disk = 50 }, overrides = { "worker-9" = { cpu = 8 } } }
  }
  expect_failures = [var.worker]
}

run "firewall_without_admin_networks" {
  command = plan
  variables {
    security = { firewall = { talos = true } }
  }
  expect_failures = [var.security]
}

run "firewall_rules_with_the_same_name" {
  command = plan
  variables {
    security = { firewall = { talos = true, admin_cidrs = ["10.0.0.0/24"], extra_rules = [
      { name = "dns", protocol = "tcp", ports = ["53"], cidrs = ["10.0.0.0/8"] },
      { name = "dns", protocol = "udp", ports = ["53"], cidrs = ["10.0.0.0/8"] },
    ] } }
  }
  expect_failures = [var.security]
}

run "log_endpoint_without_port" {
  command = plan
  variables {
    observability = { log_endpoints = ["tcp://loki"] }
  }
  expect_failures = [var.observability]
}

run "even_number_of_controlplanes" {
  command = plan
  variables {
    controlplane = { count = 2, specs = { cpu = 2, memory = 4096, disk = 50 }, overrides = {} }
  }
  expect_failures = [check.controlplane_count]
}

# The machine configs are only known once the cluster secrets exist.
run "existing_cluster" {}

run "pinned_kubelet_image" {
  command = plan
  variables {
    cluster = { name = "lab", node = "pve01", datastore = "local-lvm", vm_base_id = 700, kubernetes_version = "v1.36.3", config_patches = [yamlencode({ machine = { kubelet = { image = "ghcr.io/siderolabs/kubelet:v1.35.0" } } })] }
  }
  expect_failures = [data.talos_machine_configuration.controlplane, data.talos_machine_configuration.worker]
}

run "pinned_apiserver_image" {
  command = plan
  variables {
    cluster = { name = "lab", node = "pve01", datastore = "local-lvm", vm_base_id = 700, kubernetes_version = "v1.36.3", controlplane_config_patches = [yamlencode({ cluster = { apiServer = { image = "registry.k8s.io/kube-apiserver:v1.35.0" } } })] }
  }
  expect_failures = [data.talos_machine_configuration.controlplane]
}

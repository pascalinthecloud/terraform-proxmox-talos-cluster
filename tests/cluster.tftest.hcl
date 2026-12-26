# Proxmox and the nodes are mocked. The Talos provider is real, so the machine
# configs are the ones a cluster would get.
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

run "default_cluster" {
  assert {
    condition     = output.cluster_endpoint == "https://10.10.100.19:6443"
    error_message = "The virtual IP should be the last address before the workers."
  }
  assert {
    condition     = output.installer_images["worker-1"] == "factory.talos.dev/nocloud-installer/ce4c980550dd2ab1b17bbf2b08801c7eb59418eafe8f279833297925d67c7515:v1.14.9"
    error_message = "Nodes must use the installer with the module's extensions."
  }
  assert {
    condition = alltrue([
      for config in concat(values(data.talos_machine_configuration.controlplane)[*].machine_configuration, values(data.talos_machine_configuration.worker)[*].machine_configuration) :
      !strcontains(config, var.image.version) && !strcontains(config, output.talos_image_schematic_id)
    ])
    error_message = "The Talos version and schematic must not be in the machine config. Otherwise a Talos upgrade also applies a new Kubernetes version, past talos_cluster."
  }
  assert {
    condition     = strcontains(data.talos_machine_configuration.controlplane["controlplane-1"].machine_configuration, "kube-apiserver:v1.36.3")
    error_message = "Kubernetes must run the configured version, not the provider's default."
  }
  assert {
    condition = length(regexall("kind: (VolumeConfig|NetworkRuleConfig|NetworkDefaultActionConfig|KmsgLogConfig)", join("", concat(
      values(data.talos_machine_configuration.controlplane)[*].machine_configuration,
      values(data.talos_machine_configuration.worker)[*].machine_configuration
    )))) == 0
    error_message = "Security and observability features must be off by default."
  }
  assert {
    condition     = alltrue([for vm in merge(module.controlplane_vms.vms, module.worker_vms.vms) : vm.bios == "seabios" && vm.disk_serial == ""])
    error_message = "VMs must use BIOS without disk encryption by default."
  }
  assert {
    condition = alltrue([for image in proxmox_download_file.this :
      image.content_type == "import" && endswith(image.url, "/ce4c980550dd2ab1b17bbf2b08801c7eb59418eafe8f279833297925d67c7515/v1.14.9/nocloud-amd64.qcow2") && endswith(image.file_name, ".qcow2")
    ])
    error_message = "Proxmox only imports uncompressed images of the content type \"import\" without SSH."
  }
}

run "kernel_arguments_keep_the_interface_name" {
  command = plan
  variables {
    image = { version = "v1.14.9", extensions = ["qemu-guest-agent"], extra_kernel_args = ["intel_iommu=on"] }
  }
  assert {
    condition     = local.kernel_args == tolist(["net.ifnames=0", "intel_iommu=on"])
    error_message = "Without net.ifnames=0 there is no eth0, and the node loses its network."
  }
}

run "kernel_arguments_of_the_user_win" {
  command = plan
  variables {
    image = { version = "v1.14.9", extensions = ["qemu-guest-agent"], extra_kernel_args = ["intel_iommu=on", "net.ifnames=0"] }
  }
  assert {
    condition     = local.kernel_args == tolist(["intel_iommu=on", "net.ifnames=0"])
    error_message = "An argument the user already set must not be added again, because that changes the image."
  }
}

run "other_interface_names" {
  command = plan
  variables {
    cluster = { name = "lab", node = "pve01", datastore = "local-lvm", vm_base_id = 700, kubernetes_version = "v1.36.3", ha_vip_interface = "ens18" }
  }
  assert {
    condition     = length(local.kernel_args) == 0
    error_message = "net.ifnames=0 would rename the configured interface."
  }
}

# Another registry is fine, and so are images in manifests.
run "kubernetes_images_with_the_right_version" {
  state_key = "images"
  variables {
    cluster = { name = "lab", node = "pve01", datastore = "local-lvm", vm_base_id = 700, kubernetes_version = "v1.36.3", config_patches = [yamlencode({
      machine = { kubelet = { image = "registry.example.com/siderolabs/kubelet:v1.36.3" } }
      cluster = { inlineManifests = [{ name = "other", contents = "spec:\n        image: registry.example.com/kube-proxy:v1.30.0\n" }] }
    })] }
  }
  assert {
    condition     = strcontains(data.talos_machine_configuration.worker["worker-1"].machine_configuration, "registry.example.com/siderolabs/kubelet:v1.36.3") && strcontains(data.talos_machine_configuration.controlplane["controlplane-1"].machine_configuration, "kube-proxy:v1.30.0")
    error_message = "The patches must reach the machine config."
  }
}

run "node_overrides" {
  variables {
    controlplane = {
      count = 3
      specs = { cpu = 2, memory = 4096, disk = 50 }
      overrides = {
        "controlplane-1" = { cpu = 4, node = "pve02", network = { cidr = "10.10.101.0/25", ip_address = "10.10.101.50", gateway = "10.10.101.1", vlan_id = 1101 } }
      }
    }
  }
  assert {
    condition     = strcontains(data.talos_machine_configuration.controlplane["controlplane-1"].machine_configuration, "gateway: 10.10.101.1\n") && strcontains(data.talos_machine_configuration.controlplane["controlplane-1"].machine_configuration, "- 10.10.101.50/25")
    error_message = "The gateway and address override must reach the machine config."
  }
  assert {
    condition     = local.vms["controlplane-1"].vlan_id == 1101 && local.vms["controlplane-1"].gateway == "10.10.101.1" && local.vms["controlplane-1"].cpu == 4 && local.vms["controlplane-1"].node == "pve02"
    error_message = "The overrides must reach the VM."
  }
  assert {
    condition     = local.vms["controlplane-2"].vlan_id == 1100 && local.vms["controlplane-2"].gateway == "10.10.100.1" && local.vms["controlplane-2"].node == "pve01"
    error_message = "Overrides must not affect other nodes."
  }
}

# Encrypting a running node or switching its firmware would keep it from booting.
run "security_settings_do_not_touch_existing_nodes" {
  variables {
    security = { secure_boot = true, disk_encryption = true }
    worker   = { count = 3, specs = { cpu = 2, memory = 4096, disk = 50 } }
  }
  expect_failures = [check.node_security] # the warning that lists the old nodes
}

run "only_the_new_node_is_encrypted" {
  variables {
    security = { secure_boot = true, disk_encryption = true }
    worker   = { count = 3, specs = { cpu = 2, memory = 4096, disk = 50 } }
  }
  expect_failures = [check.node_security]
  assert {
    condition     = !strcontains(data.talos_machine_configuration.worker["worker-1"].machine_configuration, "VolumeConfig") && !strcontains(output.installer_images["worker-1"], "secureboot") && module.worker_vms.vms["worker-1"].bios == "seabios"
    error_message = "worker-1 existed before and must stay as it is."
  }
  assert {
    condition     = strcontains(data.talos_machine_configuration.worker["worker-3"].machine_configuration, "VolumeConfig") && strcontains(output.installer_images["worker-3"], "nocloud-installer-secureboot") && module.worker_vms.vms["worker-3"].bios == "ovmf"
    error_message = "worker-3 is new and must be encrypted and use SecureBoot."
  }
}

run "turning_encryption_off_keeps_encrypted_nodes_working" {
  variables {
    worker = { count = 3, specs = { cpu = 2, memory = 4096, disk = 50 } }
  }
  expect_failures = [check.node_security]
  assert {
    condition     = strcontains(data.talos_machine_configuration.worker["worker-3"].machine_configuration, "VolumeConfig") && strcontains(output.installer_images["worker-3"], "secureboot")
    error_message = "An encrypted node needs its encryption config to boot, whatever the variable says."
  }
}

run "everything_enabled" {
  state_key = "secure"
  variables {
    security = {
      secure_boot     = true
      disk_encryption = true
      firewall = {
        talos       = true
        proxmox     = true
        admin_cidrs = ["10.0.0.0/24"]
        extra_rules = [{ name = "ingress", ports = ["443", "30000-32767"], cidrs = ["0.0.0.0/0"], role = "worker" }]
      }
    }
    observability = {
      control_plane_metrics = true
      metrics_cidrs         = ["10.0.9.0/24"]
      log_endpoints         = ["tcp://10.0.0.5:6051"]
      kubelet_server_certs  = true
      serial_console        = true
    }
  }
  assert {
    condition     = length(regexall("kind: VolumeConfig", data.talos_machine_configuration.worker["worker-1"].machine_configuration)) == 2 && strcontains(data.talos_machine_configuration.worker["worker-1"].machine_configuration, "checkSecurebootStatusOnEnroll: true")
    error_message = "STATE and EPHEMERAL must be encrypted with TPM keys."
  }
  assert {
    condition     = endswith(proxmox_download_file.secure_boot["pve01"].url, "/nocloud-amd64-secureboot.qcow2")
    error_message = "SecureBoot nodes need the SecureBoot image."
  }
  assert {
    condition     = strcontains(data.talos_machine_configuration.worker["worker-1"].machine_configuration, "ingress: block") && !strcontains(data.talos_machine_configuration.worker["worker-1"].machine_configuration, "name: etcd") && strcontains(data.talos_machine_configuration.controlplane["controlplane-1"].machine_configuration, "name: etcd")
    error_message = "The firewall must block by default and open etcd on controlplanes only."
  }
  assert {
    condition     = [for rule in local.firewall_rules : rule.cidrs if rule.name == "etcd"][0] == tolist(["10.10.100.10/32", "10.10.100.11/32", "10.10.100.12/32", "10.10.100.19/32"])
    error_message = "Only controlplanes may reach etcd."
  }
  assert {
    condition     = strcontains(data.talos_machine_configuration.worker["worker-1"].machine_configuration, "name: extra-ingress") && !strcontains(data.talos_machine_configuration.controlplane["controlplane-1"].machine_configuration, "name: extra-ingress")
    error_message = "Extra rules must respect their role."
  }
  assert {
    condition     = anytrue([for rule in local.proxmox_firewall_rules.worker : rule.comment == "extra-ingress" && rule.dport == "443,30000:32767"])
    error_message = "Proxmox needs port ranges with a colon."
  }
  assert {
    condition     = strcontains(data.talos_machine_configuration.controlplane["controlplane-1"].machine_configuration, "listen-metrics-urls: http://0.0.0.0:2381") && strcontains(data.talos_machine_configuration.worker["worker-1"].machine_configuration, "kind: KmsgLogConfig") && strcontains(data.talos_machine_configuration.worker["worker-1"].machine_configuration, "rotate-server-certificates: \"true\"")
    error_message = "Metrics, log shipping and kubelet certificates must be configured."
  }
}

run "firewall_without_pod_networks" {
  command = plan
  variables {
    security = { firewall = { proxmox = true, admin_cidrs = ["10.0.0.0/24"], pod_cidrs = [] } }
  }
  assert {
    condition = alltrue([
      for rule in concat(local.proxmox_firewall_rules.controlplane, local.proxmox_firewall_rules.worker) : rule.comment == "ping" || try(length(rule.source) > 0, false)
    ])
    error_message = "A rule without a source allows all traffic."
  }
}

run "firewall_with_ipv6" {
  command = plan
  variables {
    security      = { firewall = { proxmox = true, admin_cidrs = ["10.0.0.0/24", "fd00:10::/64"], pod_cidrs = ["10.244.0.0/16", "fd00:244::/56"] } }
    observability = { control_plane_metrics = true, metrics_cidrs = ["fd00:9::/64"] }
  }
  assert {
    condition = alltrue([
      for rule in local.proxmox_firewall_rules.controlplane : !(strcontains(coalesce(rule.source, "none"), ":") && strcontains(coalesce(rule.source, "none"), "."))
    ])
    error_message = "Proxmox refuses rules that mix IPv4 and IPv6."
  }
  assert {
    condition     = toset([for rule in local.proxmox_firewall_rules.controlplane : rule.source if rule.comment == "pod-network"]) == toset(["10.244.0.0/16", "fd00:244::/56"])
    error_message = "Both address families must get their rule."
  }
}

run "proxmox_firewall_is_left_alone_by_default" {
  command = plan
  assert {
    condition     = !local.proxmox_firewall.managed && !local.proxmox_firewall.enabled
    error_message = "The module must not touch the Proxmox firewall unless asked to."
  }
}

run "proxmox_firewall_can_be_switched_off" {
  command = plan
  variables {
    security = { firewall = { proxmox = false } }
  }
  assert {
    condition     = local.proxmox_firewall.managed && !local.proxmox_firewall.enabled && length(local.proxmox_firewall_rules.worker) > 1
    error_message = "The rules must stay when the firewall is switched off, else Proxmox blocks everything for a moment."
  }
}

run "encryption_without_secure_boot" {
  state_key = "encrypted"
  variables {
    security = { disk_encryption = true }
  }
  assert {
    condition     = strcontains(data.talos_machine_configuration.worker["worker-1"].machine_configuration, "nodeID: {}") && output.nodes["worker-1"].disk_encryption == "node_id"
    error_message = "Without a TPM, the key must be derived from the node ID."
  }
}

run "single_controlplane" {
  state_key = "single"
  variables {
    controlplane = { count = 1, specs = { cpu = 2, memory = 4096, disk = 50 } }
    worker       = { count = 0, specs = { cpu = 2, memory = 4096, disk = 50 } }
  }
  assert {
    condition     = output.cluster_endpoint == "https://10.10.100.10:6443" && output.ha_vip == null
    error_message = "A single controlplane must be reached directly."
  }
}

run "health_check_can_be_disabled" {
  command   = plan
  state_key = "single"
  variables {
    cluster      = { name = "lab", node = "pve01", datastore = "local-lvm", vm_base_id = 700, kubernetes_version = "v1.36.3", api_health_check = false }
    controlplane = { count = 1, specs = { cpu = 2, memory = 4096, disk = 50 } }
    worker       = { count = 0, specs = { cpu = 2, memory = 4096, disk = 50 } }
  }
  assert {
    condition     = length(data.http.kubernetes_api) == 0
    error_message = "Planning must be possible while the API is down."
  }
}

module "controlplane_vms" {
  source = "./modules/vm"

  nodes    = { for name in keys(local.controlplanes) : name => local.vms[name] }
  settings = local.vm_settings
  firewall = {
    enabled = var.security.firewall.proxmox
    rules   = local.proxmox_firewall_rules.controlplane
  }
}

module "worker_vms" {
  source = "./modules/vm"

  nodes    = { for name in keys(local.workers) : name => local.vms[name] }
  settings = local.vm_settings
  firewall = {
    enabled = var.security.firewall.proxmox
    rules   = local.proxmox_firewall_rules.worker
  }
}

locals {
  vms = {
    for name, node in local.nodes : name => {
      vm_id       = node.vm_id
      node        = node.node
      datastore   = node.datastore
      cpu         = node.cpu
      memory      = node.memory
      disk        = node.disk
      machine     = node.machine
      protection  = node.protection
      address     = "${node.ip_address}/${node.subnet}"
      gateway     = node.gateway
      vlan_id     = node.vlan_id
      secure_boot = node.wants_secure_boot
      disk_marker = node.wants_disk_encryption ? (node.wants_secure_boot ? local.encryption_markers.tpm : local.encryption_markers.node_id) : ""
      image_id    = node.wants_secure_boot ? proxmox_download_file.secure_boot[node.node].id : proxmox_download_file.this[node.node].id
    }
  }

  vm_settings = {
    cluster_name        = var.cluster.name
    bridge              = var.network.bridge
    dns_servers         = var.network.dns_servers
    disk_cache          = var.cluster.disk_cache
    reboot_after_update = var.cluster.reboot_after_update
    guest_agent         = local.guest_agent
    serial_console      = var.observability.serial_console
  }

  # Talos can't open an unencrypted disk once encryption is configured, and a
  # BIOS VM can't boot a SecureBoot image. So both are decided when a VM is
  # created and read back from the VM: the disk serial records the encryption,
  # the BIOS type records SecureBoot. Changing the variables later never
  # touches a running node.
  encryption_markers = {
    tpm     = "talos-luks-tpm"
    node_id = "talos-luks-nodeid"
  }
  created_vms = merge(module.controlplane_vms.vms, module.worker_vms.vms)
  node_security = {
    for name, vm in local.created_vms : name => {
      secure_boot = vm.bios == "ovmf"
      encryption  = lookup({ for type, marker in local.encryption_markers : marker => type }, vm.disk_serial, null)
    }
  }
}

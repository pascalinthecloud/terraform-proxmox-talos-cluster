resource "proxmox_virtual_environment_vm" "this" {
  for_each = var.nodes

  node_name = each.value.node
  migrate   = true # move the VM when node_name changes instead of recreating it
  name      = each.key
  description = templatefile("${path.module}/templates/description.tftpl", {
    cluster_name = var.settings.cluster_name
    node_name    = each.key
    subnet       = each.value.address
    gateway      = each.value.gateway
    cpu          = each.value.cpu
    memory       = each.value.memory
    disk         = each.value.disk
    proxmox_node = each.value.node
  })
  tags                = [var.settings.cluster_name]
  vm_id               = each.value.vm_id
  machine             = each.value.machine
  bios                = each.value.secure_boot ? "ovmf" : "seabios"
  scsi_hardware       = "virtio-scsi-single"
  protection          = each.value.protection
  reboot_after_update = var.settings.reboot_after_update
  stop_on_destroy     = true # a node that no longer runs would block the destroy until the shutdown times out

  agent {
    enabled = var.settings.guest_agent
  }

  cpu {
    cores = each.value.cpu
    type  = "host"
  }

  memory {
    dedicated = each.value.memory
  }

  network_device {
    bridge   = var.settings.bridge
    vlan_id  = each.value.vlan_id
    firewall = var.firewall.enabled
  }

  disk {
    datastore_id = each.value.datastore
    interface    = "scsi0"
    iothread     = true
    cache        = var.settings.disk_cache
    discard      = "on"
    ssd          = true
    file_format  = "raw"
    size         = each.value.disk
    import_from  = each.value.image_id
    serial       = each.value.disk_marker
  }

  boot_order = ["scsi0"]

  dynamic "efi_disk" {
    for_each = each.value.secure_boot ? [1] : []
    content {
      datastore_id      = each.value.datastore
      file_format       = "raw"
      type              = "4m"
      pre_enrolled_keys = false # Talos enrolls its own keys on the first boot
    }
  }

  dynamic "tpm_state" {
    for_each = each.value.secure_boot ? [1] : []
    content {
      datastore_id = each.value.datastore
      version      = "v2.0"
    }
  }

  dynamic "serial_device" {
    for_each = var.settings.serial_console ? [1] : []
    content {}
  }

  operating_system {
    type = "l26" # Linux kernel 2.6 and later
  }

  initialization {
    datastore_id = each.value.datastore

    dns {
      servers = var.settings.dns_servers
    }

    ip_config {
      ipv4 {
        address = each.value.address
        gateway = each.value.gateway
      }
    }
  }

  lifecycle {
    ignore_changes = [
      # The image only matters for the first boot. Talos upgrades itself after that.
      disk[0].import_from,
      disk[0].file_id, # set by v1 of this module
      # The cloud-init drive only seeds the first boot. After that, Talos takes its
      # network from the machine config. Proxmox can't swap the drive on a running
      # VM ("ide2: hotplug problem - unable to change media type").
      initialization,
      # Firmware and disk encryption are fixed when the VM is created.
      bios,
      efi_disk,
      tpm_state,
      disk[0].serial,
    ]
  }
}

resource "proxmox_virtual_environment_firewall_rules" "this" {
  for_each = var.firewall.managed ? var.nodes : {}

  node_name = proxmox_virtual_environment_vm.this[each.key].node_name
  vm_id     = proxmox_virtual_environment_vm.this[each.key].vm_id

  dynamic "rule" {
    for_each = var.firewall.rules
    content {
      type    = "in"
      action  = "ACCEPT"
      comment = rule.value.comment
      proto   = rule.value.proto
      dport   = rule.value.dport
      source  = rule.value.source
    }
  }

  # Proxmox deletes the firewall settings together with the VM. A replaced VM has
  # the same VM ID, so Terraform wouldn't notice that they are gone.
  lifecycle {
    replace_triggered_by = [proxmox_virtual_environment_vm.this[each.key].id]
  }
}

resource "proxmox_virtual_environment_firewall_options" "this" {
  for_each = var.firewall.managed ? var.nodes : {}

  # Only start dropping traffic once the rules that allow it exist.
  depends_on = [proxmox_virtual_environment_firewall_rules.this]

  node_name = proxmox_virtual_environment_vm.this[each.key].node_name
  vm_id     = proxmox_virtual_environment_vm.this[each.key].vm_id

  enabled       = var.firewall.enabled
  input_policy  = "DROP"
  output_policy = "ACCEPT"
  log_level_in  = "info" # dropped packets show up in the VM's firewall log
  ipfilter      = false  # the virtual IP and load balancer IPs move between nodes
  macfilter     = true
  dhcp          = false
  ndp           = true
  radv          = false

  lifecycle {
    replace_triggered_by = [proxmox_virtual_environment_vm.this[each.key].id]
  }
}

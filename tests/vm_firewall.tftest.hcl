# The Proxmox firewall over the life of a VM. The mocked IDs tell in which step a
# resource was created.
mock_provider "proxmox" {
  alias = "first"
  mock_resource "proxmox_virtual_environment_vm" {
    defaults = { id = "first" }
  }
  mock_resource "proxmox_virtual_environment_firewall_rules" {
    defaults = { id = "first" }
  }
  mock_resource "proxmox_virtual_environment_firewall_options" {
    defaults = { id = "first" }
  }
}
mock_provider "proxmox" {
  alias = "second"
  mock_resource "proxmox_virtual_environment_vm" {
    defaults = { id = "second" }
  }
  mock_resource "proxmox_virtual_environment_firewall_rules" {
    defaults = { id = "second" }
  }
  mock_resource "proxmox_virtual_environment_firewall_options" {
    defaults = { id = "second" }
  }
}

variables {
  nodes = { for name, id in { "worker-1" = 710, "worker-2" = 711 } : name => {
    vm_id       = id
    node        = "pve01"
    datastore   = "local-lvm"
    cpu         = 2
    memory      = 4096
    disk        = 50
    machine     = "q35"
    protection  = false
    address     = "10.10.100.20/24"
    gateway     = "10.10.100.1"
    vlan_id     = null
    secure_boot = false
    disk_marker = ""
    image_id    = "local:import/talos.qcow2"
  } }
  settings = {
    cluster_name        = "lab"
    bridge              = "vmbr0"
    dns_servers         = ["1.1.1.1"]
    disk_cache          = "none"
    reboot_after_update = false
    guest_agent         = true
    serial_console      = false
  }
  firewall = { managed = true, enabled = true, rules = [{ comment = "ping", proto = "icmp" }] }
}

run "on" {
  module {
    source = "./modules/vm"
  }
  providers = { proxmox = proxmox.first }
  assert {
    condition     = proxmox_virtual_environment_firewall_options.this["worker-1"].enabled && proxmox_virtual_environment_firewall_options.this["worker-1"].input_policy == "DROP"
    error_message = "The firewall must be on and block by default."
  }
}

run "replaced_vm_gets_its_firewall_back" {
  module {
    source = "./modules/vm"
  }
  providers = { proxmox = proxmox.second }
  plan_options {
    replace = [proxmox_virtual_environment_vm.this["worker-1"]]
  }
  assert {
    condition = alltrue([for id in [
      proxmox_virtual_environment_vm.this["worker-1"].id,
      proxmox_virtual_environment_firewall_rules.this["worker-1"].id,
      proxmox_virtual_environment_firewall_options.this["worker-1"].id,
    ] : id == "second"])
    error_message = "Proxmox deletes the firewall settings with the VM, so they must be created again."
  }
  assert {
    condition     = proxmox_virtual_environment_firewall_options.this["worker-2"].id == "first"
    error_message = "Other nodes must keep their firewall."
  }
}

run "off" {
  module {
    source = "./modules/vm"
  }
  providers = { proxmox = proxmox.second }
  variables {
    firewall = { managed = true, enabled = false, rules = [{ comment = "ping", proto = "icmp" }] }
  }
  assert {
    condition     = !proxmox_virtual_environment_firewall_options.this["worker-1"].enabled && length(proxmox_virtual_environment_firewall_rules.this["worker-1"].rule) == 1
    error_message = "Switching the firewall off must keep the rules."
  }
}

run "not_managed" {
  module {
    source = "./modules/vm"
  }
  providers = { proxmox = proxmox.second }
  variables {
    firewall = { managed = false, enabled = false, rules = [{ comment = "ping", proto = "icmp" }] }
  }
  assert {
    condition     = length(proxmox_virtual_environment_firewall_options.this) == 0 && length(proxmox_virtual_environment_firewall_rules.this) == 0
    error_message = "Without managed, the firewall of the VMs is none of our business."
  }
}

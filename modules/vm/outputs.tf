output "vms" {
  description = "What each VM looks like in Proxmox, including the properties that are fixed when it is created"
  value = {
    for name, vm in proxmox_virtual_environment_vm.this : name => {
      id          = vm.id
      vm_id       = vm.vm_id
      node        = vm.node_name
      bios        = vm.bios
      disk_serial = vm.disk[0].serial == null ? "" : vm.disk[0].serial # null on VMs from v1
    }
  }

  # Nodes are only reachable once their firewall rules exist.
  depends_on = [proxmox_virtual_environment_firewall_options.this]
}

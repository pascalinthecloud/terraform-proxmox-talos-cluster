# Upgrade path from v1. Nothing here destroys or recreates a node.

moved {
  from = proxmox_virtual_environment_vm.controlplane
  to   = module.controlplane_vms.proxmox_virtual_environment_vm.this
}

moved {
  from = proxmox_virtual_environment_vm.worker
  to   = module.worker_vms.proxmox_virtual_environment_vm.this
}

moved {
  from = proxmox_virtual_environment_download_file.this
  to   = proxmox_download_file.this
}

# Replaced by talos_machine
removed {
  from = talos_machine_configuration_apply.controlplane

  lifecycle {
    destroy = false
  }
}

removed {
  from = talos_machine_configuration_apply.worker

  lifecycle {
    destroy = false
  }
}

# Replaced by talos_cluster
removed {
  from = talos_machine_bootstrap.this

  lifecycle {
    destroy = false
  }
}

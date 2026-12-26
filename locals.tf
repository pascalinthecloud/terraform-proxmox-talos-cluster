locals {
  # Settings of each node: the override if there is one, else the cluster default.
  controlplanes = {
    for i in range(var.controlplane.count) : "controlplane-${i + 1}" => merge(
      local.node_settings["controlplane-${i + 1}"],
      {
        index = i
        vm_id = coalesce(try(var.controlplane.overrides["controlplane-${i + 1}"].vm_id, null), var.cluster.vm_base_id + i)
        ip_address = coalesce(
          try(var.controlplane.overrides["controlplane-${i + 1}"].network.ip_address, null),
          cidrhost(var.network.cidr, var.cluster.ip_base_offset + i)
        )
      }
    )
  }

  workers = {
    for i in range(var.worker.count) : "worker-${i + 1}" => merge(
      local.node_settings["worker-${i + 1}"],
      {
        index = i
        vm_id = coalesce(try(var.worker.overrides["worker-${i + 1}"].vm_id, null), var.cluster.vm_base_id + 10 + i)
        ip_address = coalesce(
          try(var.worker.overrides["worker-${i + 1}"].network.ip_address, null),
          cidrhost(var.network.cidr, var.cluster.ip_base_offset + var.worker.specs.ip_offset + i)
        )
      }
    )
  }

  nodes = merge(local.controlplanes, local.workers)

  # Everything that doesn't depend on the node's position.
  node_settings = {
    for name, node in merge(
      { for i in range(var.controlplane.count) : "controlplane-${i + 1}" => { role = var.controlplane, name = "controlplane" } },
      { for i in range(var.worker.count) : "worker-${i + 1}" => { role = var.worker, name = "worker" } },
      ) : name => {
      role         = node.name
      node         = coalesce(try(node.role.overrides[name].node, null), var.cluster.node)
      datastore    = coalesce(try(node.role.overrides[name].datastore, null), var.cluster.datastore)
      cpu          = coalesce(try(node.role.overrides[name].cpu, null), node.role.specs.cpu)
      memory       = coalesce(try(node.role.overrides[name].memory, null), node.role.specs.memory)
      disk         = coalesce(try(node.role.overrides[name].disk, null), node.role.specs.disk)
      install_disk = coalesce(try(node.role.overrides[name].install_disk, null), var.cluster.install_disk)
      machine      = coalesce(try(node.role.overrides[name].machine, null), var.cluster.machine)
      protection   = coalesce(try(node.role.overrides[name].protection, null), var.cluster.protection)

      subnet  = split("/", coalesce(try(node.role.overrides[name].network.cidr, null), var.network.cidr))[1]
      gateway = coalesce(try(node.role.overrides[name].network.gateway, null), var.network.gateway)
      vlan_id = try(coalesce(try(node.role.overrides[name].network.vlan_id, null), var.network.vlan_id), null)

      # What the node should look like. local.node_security has what it was created with.
      wants_secure_boot     = coalesce(try(node.role.overrides[name].secure_boot, null), var.security.secure_boot)
      wants_disk_encryption = coalesce(try(node.role.overrides[name].disk_encryption, null), var.security.disk_encryption)
    }
  }

  controlplane_ips = [for i in range(var.controlplane.count) : local.controlplanes["controlplane-${i + 1}"].ip_address]
  worker_ips       = [for i in range(var.worker.count) : local.workers["worker-${i + 1}"].ip_address]

  # The virtual IP is used with more than one controlplane. By default it is the last address before the workers.
  ha_vip_enabled = var.controlplane.count > 1
  ha_vip = local.ha_vip_enabled ? coalesce(
    var.cluster.ha_vip,
    cidrhost(var.network.cidr, var.cluster.ip_base_offset + var.worker.specs.ip_offset - 1)
  ) : null

  cluster_endpoint = "https://${local.ha_vip_enabled ? local.ha_vip : local.controlplane_ips[0]}:6443"
}

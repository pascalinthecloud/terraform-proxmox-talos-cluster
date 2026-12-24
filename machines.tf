# Terraform runs the instances of one resource in parallel. Rebooting several
# controlplanes at once would cost etcd its quorum, so each controlplane is its
# own resource that waits for the one before it. An error stops the chain.
#
# Workers share one resource, so a plain apply upgrades several at a time. Use
# scripts/upgrade.sh to upgrade them one by one.

# The kubeconfig that drains the nodes. It is derived from the cluster secrets and never stored in the state.
ephemeral "talos_cluster_kubeconfig" "this" {
  cluster_name    = var.cluster.name
  endpoint        = local.cluster_endpoint
  machine_secrets = talos_machine_secrets.this.machine_secrets
}

resource "talos_machine" "controlplane_1" {
  for_each   = { for name, node in local.controlplanes : name => node if node.index == 0 }
  depends_on = [module.controlplane_vms]

  node                            = each.value.ip_address
  client_configuration            = talos_machine_secrets.this.client_configuration
  machine_configuration           = data.talos_machine_configuration.controlplane[each.key].machine_configuration
  image                           = local.node_installer_image[each.key]
  drain_on_upgrade                = var.cluster.drain_on_upgrade
  kubeconfig_wo                   = ephemeral.talos_cluster_kubeconfig.this.kubeconfig_raw
  ignore_kubernetes_upgrade_drift = true # talos_cluster upgrades Kubernetes
  on_destroy                      = local.on_destroy
}

resource "talos_machine" "controlplane_2" {
  for_each   = { for name, node in local.controlplanes : name => node if node.index == 1 }
  depends_on = [talos_machine.controlplane_1]

  node                            = each.value.ip_address
  client_configuration            = talos_machine_secrets.this.client_configuration
  machine_configuration           = data.talos_machine_configuration.controlplane[each.key].machine_configuration
  image                           = local.node_installer_image[each.key]
  drain_on_upgrade                = var.cluster.drain_on_upgrade
  kubeconfig_wo                   = ephemeral.talos_cluster_kubeconfig.this.kubeconfig_raw
  ignore_kubernetes_upgrade_drift = true # talos_cluster upgrades Kubernetes
  on_destroy                      = local.on_destroy
}

resource "talos_machine" "controlplane_3" {
  for_each   = { for name, node in local.controlplanes : name => node if node.index == 2 }
  depends_on = [talos_machine.controlplane_2]

  node                            = each.value.ip_address
  client_configuration            = talos_machine_secrets.this.client_configuration
  machine_configuration           = data.talos_machine_configuration.controlplane[each.key].machine_configuration
  image                           = local.node_installer_image[each.key]
  drain_on_upgrade                = var.cluster.drain_on_upgrade
  kubeconfig_wo                   = ephemeral.talos_cluster_kubeconfig.this.kubeconfig_raw
  ignore_kubernetes_upgrade_drift = true # talos_cluster upgrades Kubernetes
  on_destroy                      = local.on_destroy
}

resource "talos_machine" "controlplane_4" {
  for_each   = { for name, node in local.controlplanes : name => node if node.index == 3 }
  depends_on = [talos_machine.controlplane_3]

  node                            = each.value.ip_address
  client_configuration            = talos_machine_secrets.this.client_configuration
  machine_configuration           = data.talos_machine_configuration.controlplane[each.key].machine_configuration
  image                           = local.node_installer_image[each.key]
  drain_on_upgrade                = var.cluster.drain_on_upgrade
  kubeconfig_wo                   = ephemeral.talos_cluster_kubeconfig.this.kubeconfig_raw
  ignore_kubernetes_upgrade_drift = true # talos_cluster upgrades Kubernetes
  on_destroy                      = local.on_destroy
}

resource "talos_machine" "controlplane_5" {
  for_each   = { for name, node in local.controlplanes : name => node if node.index == 4 }
  depends_on = [talos_machine.controlplane_4]

  node                            = each.value.ip_address
  client_configuration            = talos_machine_secrets.this.client_configuration
  machine_configuration           = data.talos_machine_configuration.controlplane[each.key].machine_configuration
  image                           = local.node_installer_image[each.key]
  drain_on_upgrade                = var.cluster.drain_on_upgrade
  kubeconfig_wo                   = ephemeral.talos_cluster_kubeconfig.this.kubeconfig_raw
  ignore_kubernetes_upgrade_drift = true # talos_cluster upgrades Kubernetes
  on_destroy                      = local.on_destroy
}

resource "talos_machine" "worker" {
  for_each   = local.workers
  depends_on = [module.worker_vms, talos_machine.controlplane_5]

  node                            = each.value.ip_address
  client_configuration            = talos_machine_secrets.this.client_configuration
  machine_configuration           = data.talos_machine_configuration.worker[each.key].machine_configuration
  image                           = local.node_installer_image[each.key]
  drain_on_upgrade                = var.cluster.drain_on_upgrade
  kubeconfig_wo                   = ephemeral.talos_cluster_kubeconfig.this.kubeconfig_raw
  ignore_kubernetes_upgrade_drift = true # talos_cluster upgrades Kubernetes
  on_destroy                      = local.on_destroy
}

locals {
  on_destroy = {
    reset    = var.cluster.reset_on_destroy
    graceful = true # drain the node and leave etcd first
    reboot   = false
  }
}

data "talos_machine_configuration" "controlplane" {
  for_each = local.controlplanes

  cluster_name       = var.cluster.name
  cluster_endpoint   = local.cluster_endpoint
  machine_type       = "controlplane"
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.cluster.config_contract
  kubernetes_version = var.cluster.kubernetes_version
  config_patches = concat(
    local.node_patches[each.key],
    local.controlplane_patches,
    var.cluster.config_patches,
    var.cluster.controlplane_config_patches
  )
}

data "talos_machine_configuration" "worker" {
  for_each = local.workers

  cluster_name       = var.cluster.name
  cluster_endpoint   = local.cluster_endpoint
  machine_type       = "worker"
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.cluster.config_contract
  kubernetes_version = var.cluster.kubernetes_version
  config_patches = concat(
    local.node_patches[each.key],
    var.cluster.config_patches,
    var.cluster.worker_config_patches
  )
}

# The user's patches come last, so they win over everything here.
locals {
  # Patches for every node.
  node_patches = {
    for name, node in local.nodes : name => concat(
      [
        yamlencode({
          machine = {
            install = {
              disk = node.install_disk
              # Only a placeholder that must never change. The disk image already contains
              # Talos, and talos_machine installs the right image. With the real image here,
              # every Talos upgrade would change the config. talos_machine would then apply it
              # together with a new kubernetes_version, before talos_cluster can upgrade
              # Kubernetes step by step.
              image = "ghcr.io/siderolabs/installer:${var.cluster.config_contract}.0"
            }
            network = {
              nameservers = var.network.dns_servers
              interfaces = [merge(
                {
                  interface = var.cluster.ha_vip_interface
                  dhcp      = false
                  addresses = ["${node.ip_address}/${node.subnet}"]
                  routes    = [{ network = "0.0.0.0/0", gateway = node.gateway }]
                },
                node.role == "controlplane" && local.ha_vip_enabled ? { vip = { ip = local.ha_vip } } : {}
              )]
            }
          }
        }),
        yamlencode({
          apiVersion = "v1alpha1"
          kind       = "HostnameConfig"
          hostname   = name
          auto       = "off"
        }),
      ],
      local.encryption_patches[name],
      local.talos_firewall_patches[node.role],
      local.logging_patches[name],
      var.observability.kubelet_server_certs ? [yamlencode({
        machine = { kubelet = { extraArgs = { rotate-server-certificates = "true" } } }
      })] : [],
    )
  }

  controlplane_patches = concat(
    [yamlencode({ cluster = { allowSchedulingOnControlPlanes = var.cluster.allow_scheduling_on_controlplanes } })],
    var.observability.control_plane_metrics ? [yamlencode({
      cluster = {
        controllerManager = { extraArgs = { bind-address = "0.0.0.0" } }
        scheduler         = { extraArgs = { bind-address = "0.0.0.0" } }
        proxy             = { extraArgs = { metrics-bind-address = "0.0.0.0:10249" } }
        etcd              = { extraArgs = { listen-metrics-urls = "http://0.0.0.0:2381" } }
      }
    })] : []
  )

  encryption_patches = {
    for name, security in local.node_security : name => security.encryption == null ? [] : [
      for partition in ["STATE", "EPHEMERAL"] : yamlencode({
        apiVersion = "v1alpha1"
        kind       = "VolumeConfig"
        name       = partition
        encryption = {
          provider = "luks2"
          keys = [merge(
            { slot = 0 },
            { for type, key in { tpm = { checkSecurebootStatusOnEnroll = true }, node_id = {} } : (type == "tpm" ? "tpm" : "nodeID") => key if type == security.encryption }
          )]
        }
      })
    ]
  }

  logging_patches = {
    for name, node in local.nodes : name => length(var.observability.log_endpoints) == 0 ? [] : concat(
      [yamlencode({
        machine = {
          logging = {
            destinations = [for endpoint in var.observability.log_endpoints : {
              endpoint  = endpoint
              format    = "json_lines"
              extraTags = { cluster = var.cluster.name, node = name }
            }]
          }
        }
      })],
      [for index, endpoint in var.observability.log_endpoints : yamlencode({
        apiVersion = "v1alpha1"
        kind       = "KmsgLogConfig"
        name       = "remote-${index + 1}"
        url        = endpoint
      })]
    )
  }

  node_installer_image = {
    for name, security in local.node_security : name => security.secure_boot ? local.installer_image.secure_boot : local.installer_image.default
  }
}

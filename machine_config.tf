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

  # A patch that pins a Kubernetes image wins over cluster.kubernetes_version. The
  # next config change would then put all nodes back on that version at once.
  # The images are matched by their depth, so manifests inside the config don't count.
  lifecycle {
    postcondition {
      condition = alltrue([
        for image in regexall("(?m)^ {8}image: \\S*/(?:kubelet|kube-[a-z-]+):([^\\s@]+)", self.machine_configuration) : image[0] == var.cluster.kubernetes_version
      ])
      error_message = "A config patch sets a Kubernetes image with another version than cluster.kubernetes_version (${var.cluster.kubernetes_version}). Remove the images of kubelet, kube-apiserver, kube-controller-manager, kube-scheduler and kube-proxy from your config patches."
    }
  }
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

  # A patch that pins a Kubernetes image wins over cluster.kubernetes_version. The
  # next config change would then put all nodes back on that version at once.
  # The images are matched by their depth, so manifests inside the config don't count.
  lifecycle {
    postcondition {
      condition = alltrue([
        for image in regexall("(?m)^ {8}image: \\S*/(?:kubelet|kube-[a-z-]+):([^\\s@]+)", self.machine_configuration) : image[0] == var.cluster.kubernetes_version
      ])
      error_message = "A config patch sets a Kubernetes image with another version than cluster.kubernetes_version (${var.cluster.kubernetes_version}). Remove the images of kubelet, kube-apiserver, kube-controller-manager, kube-scheduler and kube-proxy from your config patches."
    }
  }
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

# The certificates and tokens of the cluster. Losing or replacing them means
# losing access to every node, so Terraform refuses to destroy them.
resource "talos_machine_secrets" "this" {
  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = length(distinct(values(local.nodes)[*].vm_id)) == length(local.nodes)
      error_message = "Several nodes have the same VM ID: ${jsonencode({ for name, node in local.nodes : name => node.vm_id })}."
    }

    precondition {
      condition     = length(distinct(compact(concat(values(local.nodes)[*].ip_address, [local.ha_vip])))) == length(local.nodes) + (local.ha_vip_enabled ? 1 : 0)
      error_message = "Several nodes have the same IP address, or a node uses the virtual IP ${coalesce(local.ha_vip, "(none)")}: ${jsonencode({ for name, node in local.nodes : name => node.ip_address })}."
    }

    precondition {
      condition     = tonumber(split(".", var.cluster.config_contract)[1]) <= tonumber(split(".", var.image.version)[1])
      error_message = "cluster.config_contract (${var.cluster.config_contract}) must not be newer than image.version (${var.image.version})."
    }

    precondition {
      condition     = tonumber(split(".", var.image.version)[1]) >= 14 || !anytrue(values(local.nodes)[*].wants_secure_boot)
      error_message = "SecureBoot needs Talos v1.14 or later. Older disk images can't enroll the SecureBoot keys on their own."
    }
  }
}

data "talos_client_configuration" "this" {
  cluster_name         = var.cluster.name
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = local.controlplane_ips
}

# Bootstraps etcd on a new cluster and upgrades Kubernetes node by node when
# the version changes. Waits for the workers so that a Talos and a Kubernetes
# upgrade in the same apply never overlap.
resource "talos_cluster" "this" {
  depends_on = [talos_machine.controlplane_5, talos_machine.worker]

  node                 = local.controlplane_ips[0]
  control_plane_nodes  = local.controlplane_ips
  client_configuration = talos_machine_secrets.this.client_configuration
  kubernetes_version   = var.cluster.kubernetes_version
}

resource "talos_cluster_kubeconfig" "this" {
  depends_on = [talos_cluster.this]

  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = local.controlplane_ips[0]
  endpoint             = local.controlplane_ips[0]
}

# Waits for the Kubernetes API through the cluster endpoint. With several
# controlplanes that is the virtual IP, so one failed node doesn't block a plan.
data "http" "kubernetes_api" {
  count      = var.cluster.api_health_check ? 1 : 0
  depends_on = [talos_cluster.this]

  url             = "${local.cluster_endpoint}/readyz"
  ca_cert_pem     = base64decode(talos_cluster_kubeconfig.this.kubernetes_client_configuration.ca_certificate)
  client_cert_pem = base64decode(talos_cluster_kubeconfig.this.kubernetes_client_configuration.client_certificate)
  client_key_pem  = base64decode(talos_cluster_kubeconfig.this.kubernetes_client_configuration.client_key)

  retry {
    attempts     = 60
    min_delay_ms = 5000
    max_delay_ms = 5000
  }

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "The Kubernetes API at ${local.cluster_endpoint} answered with status ${self.status_code}. Set cluster.api_health_check to false to plan without this check."
    }
  }
}

check "controlplane_count" {
  assert {
    condition     = var.controlplane.count % 2 == 1
    error_message = "${var.controlplane.count} controlplanes tolerate no more failures than ${var.controlplane.count - 1}. Use 1, 3 or 5."
  }
}

check "node_security" {
  assert {
    condition = alltrue([
      for name, node in local.nodes : node.wants_secure_boot == local.node_security[name].secure_boot && node.wants_disk_encryption == (local.node_security[name].encryption != null)
    ])
    error_message = "These nodes were created with other SecureBoot or disk encryption settings than configured now: ${join(", ", [
      for name, node in local.nodes : name if node.wants_secure_boot != local.node_security[name].secure_boot || node.wants_disk_encryption != (local.node_security[name].encryption != null)
    ])}. They keep running as they are. Replace them one by one to change it, see the security guide."
  }
}

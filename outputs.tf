output "talosconfig" {
  description = "Talos configuration file for the cluster"
  value       = data.talos_client_configuration.this.talos_config
  sensitive   = true
}

output "kubeconfig" {
  description = "Kubernetes kubeconfig for the cluster. The file itself is in the kubeconfig attribute"
  value = {
    client_key  = talos_cluster_kubeconfig.this.kubernetes_client_configuration.client_key
    client_cert = talos_cluster_kubeconfig.this.kubernetes_client_configuration.client_certificate
    ca_cert     = talos_cluster_kubeconfig.this.kubernetes_client_configuration.ca_certificate
    host        = talos_cluster_kubeconfig.this.kubernetes_client_configuration.host
    kubeconfig  = talos_cluster_kubeconfig.this.kubeconfig_raw
  }
  sensitive = true
}

output "talos_health" {
  description = "Status of the Kubernetes API. Other resources can depend on it to wait until the API is ready"
  value = {
    url         = "${local.cluster_endpoint}/readyz"
    status_code = one(data.http.kubernetes_api[*].status_code)
    ready       = var.cluster.api_health_check ? one(data.http.kubernetes_api[*].status_code) == 200 : null
  }

  depends_on = [talos_cluster.this]
}

output "nodes" {
  description = "All nodes with role, IP address, VM ID, Proxmox node, and the security features they were created with"
  value = {
    for name, node in local.nodes : name => {
      role            = node.role
      ip_address      = node.ip_address
      vm_id           = node.vm_id
      proxmox_node    = node.node
      secure_boot     = local.node_security[name].secure_boot
      disk_encryption = local.node_security[name].encryption
    }
  }
}

output "versions" {
  description = "Talos and Kubernetes versions the nodes are kept at"
  value = {
    talos      = var.image.version
    kubernetes = var.cluster.kubernetes_version
  }
}

output "talos_image_schematic_id" {
  description = "ID of the Talos image schematic"
  value       = local.schematic_id
}

output "installer_images" {
  description = "Installer image of each node, for manual use with talosctl upgrade"
  value       = local.node_installer_image
}

output "ha_vip_enabled" {
  description = "Whether HA VIP is enabled for the cluster"
  value       = local.ha_vip_enabled
}

output "ha_vip" {
  description = "HA VIP address for the cluster (when HA is enabled)"
  value       = local.ha_vip
}

output "cluster_endpoint" {
  description = "Kubernetes API endpoint for the cluster"
  value       = local.cluster_endpoint
}

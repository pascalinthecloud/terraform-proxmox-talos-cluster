# A highly available cluster on three Proxmox nodes with every security and observability feature.
terraform {
  required_version = ">= 1.11.0"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = ">= 0.100.0, < 1.0.0"
    }
    talos = {
      source  = "siderolabs/talos"
      version = ">= 0.12.0, < 1.0.0"
    }
  }
}

variable "proxmox_api_token" {
  type      = string
  sensitive = true
}

provider "proxmox" {
  endpoint  = "https://pve01.example.com:8006/"
  api_token = var.proxmox_api_token
}

module "k8s_cluster" {
  source = "git::https://github.com/pascalinthecloud/terraform-proxmox-talos-cluster.git?ref=v2.0.0" # x-release-please-version

  cluster = {
    name                              = "production"
    kubernetes_version                = "v1.36.3"
    node                              = "pve01"
    datastore                         = "local-lvm"
    vm_base_id                        = 700
    allow_scheduling_on_controlplanes = false
    ha_vip                            = "10.10.100.9"
    config_patches = [yamlencode({
      machine = {
        time = { servers = ["time.cloudflare.com"] }
      }
    })]
  }

  image = {
    version    = "v1.14.9"
    extensions = ["qemu-guest-agent", "iscsi-tools", "util-linux-tools"]
  }

  network = {
    cidr        = "10.10.100.0/24"
    gateway     = "10.10.100.1"
    dns_servers = ["10.0.10.1", "1.1.1.1"]
    vlan_id     = 1100
  }

  # One controlplane on each Proxmox node, so the cluster survives the loss of one.
  controlplane = {
    count = 3
    specs = {
      cpu    = 2
      memory = 4096
      disk   = 50
    }
    overrides = {
      "controlplane-2" = { node = "pve02" }
      "controlplane-3" = { node = "pve03" }
    }
  }

  worker = {
    count = 3
    specs = {
      cpu    = 4
      memory = 8192
      disk   = 100
    }
    overrides = {
      "worker-2" = { node = "pve02" }
      "worker-3" = {
        node   = "pve03"
        memory = 16384
        network = {
          ip_address = "10.10.101.150"
          cidr       = "10.10.101.0/24"
          gateway    = "10.10.101.1"
          vlan_id    = 1101
        }
      }
    }
  }

  security = {
    secure_boot     = true
    disk_encryption = true
    firewall = {
      talos       = true
      proxmox     = true
      admin_cidrs = ["10.0.10.0/24"] # must include the machine that runs Terraform
      extra_rules = [
        { name = "ingress", ports = ["80", "443"], cidrs = ["0.0.0.0/0"], role = "worker" },
        { name = "node-exporter", ports = ["9100"], cidrs = ["10.10.100.0/24", "10.244.0.0/16"] },
      ]
    }
  }

  observability = {
    control_plane_metrics = true
    log_endpoints         = ["tcp://10.0.10.5:6051"]
    kubelet_server_certs  = true # needs a certificate approver in the cluster
    serial_console        = true
  }
}

output "kubeconfig" {
  value     = module.k8s_cluster.kubeconfig.kubeconfig
  sensitive = true
}

output "talosconfig" {
  value     = module.k8s_cluster.talosconfig
  sensitive = true
}

output "nodes" {
  value = module.k8s_cluster.nodes
}

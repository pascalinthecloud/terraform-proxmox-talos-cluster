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
    name               = "homelab"
    kubernetes_version = "v1.36.3"
    node               = "pve01"
    datastore          = "local-lvm"
    vm_base_id         = 700
  }

  image = {
    version    = "v1.14.9"
    extensions = ["qemu-guest-agent"]
  }

  network = {
    cidr        = "10.10.100.0/24"
    gateway     = "10.10.100.1"
    dns_servers = ["10.0.10.1", "1.1.1.1"]
  }

  controlplane = {
    count = 1
    specs = {
      cpu    = 2
      memory = 4096
      disk   = 50
    }
  }

  worker = {
    count = 2
    specs = {
      cpu    = 2
      memory = 6144
      disk   = 50
    }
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

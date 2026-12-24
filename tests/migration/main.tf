terraform {
  required_version = ">= 1.11.0"

  required_providers {
    proxmox = { source = "bpg/proxmox" }
    talos   = { source = "siderolabs/talos" }
    http    = { source = "hashicorp/http" }
  }
}

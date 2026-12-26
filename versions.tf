terraform {
  # 1.11 introduced write-only arguments, which keep the drain kubeconfig out of the state.
  required_version = ">= 1.11.0"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = ">= 0.100.0, < 1.0.0" # first release with proxmox_download_file
    }
    talos = {
      source  = "siderolabs/talos"
      version = ">= 0.12.0, < 1.0.0" # first release with talos_machine and talos_cluster
    }
    http = {
      source  = "hashicorp/http"
      version = ">= 3.5.0, < 4.0.0" # first release with client certificates
    }
  }
}

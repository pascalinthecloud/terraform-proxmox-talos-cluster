<!-- BEGIN_TF_DOCS -->
# terraform-proxmox-talos-cluster

A Terraform module that runs a Kubernetes cluster on Proxmox VE with Talos Linux. It downloads the Talos image, creates the VMs, configures and bootstraps the cluster, and upgrades Talos and Kubernetes later on.

- **Upgrades:** raise a version and run [one script](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/upgrade_talos/). It drains and upgrades one node at a time and stops at the first problem.
- **Security:** no SSH access to Proxmox needed. SecureBoot with a virtual TPM, disk encryption and firewalls are [one setting each](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/security/).
- **Observability:** [metrics of the control plane, log shipping and a serial console](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/observability/).

Start with the [documentation](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/setup/). If you use version 1 of this module, read the [migration guide](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/migrate_v2/) before you update.

Feel free to contact me, open an issue, or contribute to the project. Your feedback and contributions are always welcome! 🤓

## Example

This is [examples/basic](examples/basic/main.tf). [examples/complete](examples/complete/main.tf) shows a highly available cluster with every feature.

```hcl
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
  source = "git::https://github.com/pascalinthecloud/terraform-proxmox-talos-cluster.git?ref=v2.0.0"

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
```

## Requirements

| Name | Version |
|------|---------|
| terraform | >= 1.11.0 |
| http | >= 3.5.0, < 4.0.0 |
| proxmox | >= 0.100.0, < 1.0.0 |
| talos | >= 0.12.0, < 1.0.0 |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| cluster | Cluster configuration | <pre>object({<br/>    name                              = string                           # The name of the cluster<br/>    kubernetes_version                = string                           # Kubernetes version, e.g. "v1.36.3". Raising it runs a rolling Kubernetes upgrade. On an existing cluster, start with the version it runs today<br/>    config_contract                   = optional(string, "v1.12")        # Talos version whose config format is generated ("v1.12" or "v1.13"). Set it once when the cluster is created; it isn't the installed Talos version<br/>    config_patches                    = optional(list(string), [])       # Patches for the machine configuration of all nodes<br/>    controlplane_config_patches       = optional(list(string), [])       # Patches for controlplane nodes only, applied after config_patches<br/>    worker_config_patches             = optional(list(string), [])       # Patches for worker nodes only, applied after config_patches<br/>    allow_scheduling_on_controlplanes = optional(bool, true)             # Run normal workloads on controlplane nodes<br/>    node                              = string                           # Default Proxmox node for the VMs<br/>    datastore                         = string                           # Default datastore for the VMs<br/>    vm_base_id                        = number                           # First VM ID. Controlplanes count up from it, workers from vm_base_id + 10<br/>    install_disk                      = optional(string, "/dev/sda")     # The disk Talos is installed on<br/>    machine                           = optional(string, "q35")          # QEMU machine type, e.g. "pc-q35-10.1" to pin<br/>    disk_cache                        = optional(string, "writethrough") # QEMU cache mode of the Talos disk. "none" avoids caching twice in the host page cache<br/>    protection                        = optional(bool, true)             # Proxmox refuses to delete protected VMs. Set false (or use a node override) before removing nodes<br/>    reboot_after_update               = optional(bool, false)            # Let the provider reboot VMs for changes that need a cold start. This can reboot all nodes at once<br/>    reset_on_destroy                  = optional(bool, false)            # Wipe Talos and leave etcd when a node is removed. Apply it before you lower a count<br/>    drain_on_upgrade                  = optional(bool, true)             # Cordon and drain each node before a Talos upgrade reboots it<br/>    api_health_check                  = optional(bool, true)             # Wait for the Kubernetes API on every plan. Set false to plan while the API is down<br/>    ip_base_offset                    = optional(number, 10)             # Offset of the first controlplane IP in network.cidr<br/>    ha_vip                            = optional(string, null)           # Virtual IP of the Kubernetes API, used with more than one controlplane. null = last IP before the workers<br/>    ha_vip_interface                  = optional(string, "eth0")         # Network interface of the nodes, also used for the virtual IP<br/>  })</pre> | n/a | yes |
| controlplane | Specification of controlplane nodes. Override keys are "controlplane-1", "controlplane-2", ... | <pre>object({<br/>    count = number # 1, 3 or 5<br/>    specs = object({<br/>      cpu    = number<br/>      memory = number<br/>      disk   = number<br/>    })<br/>    overrides = optional(map(object({<br/>      datastore       = optional(string, null)<br/>      vm_id           = optional(number, null)<br/>      node            = optional(string, null) # Changing it migrates the VM<br/>      cpu             = optional(number, null)<br/>      memory          = optional(number, null)<br/>      disk            = optional(number, null)<br/>      install_disk    = optional(string, null)<br/>      machine         = optional(string, null)<br/>      protection      = optional(bool, null)<br/>      secure_boot     = optional(bool, null) # Only used when the VM is created<br/>      disk_encryption = optional(bool, null) # Only used when the VM is created<br/>      network = optional(object({<br/>        ip_address = string<br/>        cidr       = string<br/>        gateway    = string<br/>        vlan_id    = optional(number, null) # null = network.vlan_id<br/>      }), null)<br/>    })), {})<br/>  })</pre> | n/a | yes |
| image | Talos image configuration. Raising the version upgrades the running nodes, see the upgrade guide | <pre>object({<br/>    version           = string                                        # Talos version, e.g. "v1.14.9"<br/>    extensions        = list(string)                                  # Names of official system extensions. Include "qemu-guest-agent" so Proxmox can see and shut down the nodes<br/>    extra_kernel_args = optional(list(string), ["net.ifnames=0"])     # Kernel arguments built into the image<br/>    factory_url       = optional(string, "https://factory.talos.dev") # Image factory<br/>    arch              = optional(string, "amd64")<br/>    platform          = optional(string, "nocloud")<br/>    proxmox_datastore = optional(string, "local") # Datastore for the downloaded images. Its content types must include "import"<br/>  })</pre> | n/a | yes |
| network | Network configuration for nodes | <pre>object({<br/>    bridge      = optional(string, "vmbr0") # Proxmox bridge of the network interface<br/>    cidr        = string<br/>    gateway     = string<br/>    dns_servers = list(string)<br/>    vlan_id     = optional(number, null)<br/>  })</pre> | n/a | yes |
| worker | Specification of worker nodes. Override keys are "worker-1", "worker-2", ... | <pre>object({<br/>    count = number<br/>    specs = object({<br/>      ip_offset = optional(number, 10) # Offset of the first worker IP from the first controlplane IP<br/>      cpu       = number<br/>      memory    = number<br/>      disk      = number<br/>    })<br/>    overrides = optional(map(object({<br/>      datastore       = optional(string, null)<br/>      vm_id           = optional(number, null)<br/>      node            = optional(string, null) # Changing it migrates the VM<br/>      cpu             = optional(number, null)<br/>      memory          = optional(number, null)<br/>      disk            = optional(number, null)<br/>      install_disk    = optional(string, null)<br/>      machine         = optional(string, null)<br/>      protection      = optional(bool, null)<br/>      secure_boot     = optional(bool, null) # Only used when the VM is created<br/>      disk_encryption = optional(bool, null) # Only used when the VM is created<br/>      network = optional(object({<br/>        ip_address = string<br/>        cidr       = string<br/>        gateway    = string<br/>        vlan_id    = optional(number, null) # null = network.vlan_id<br/>      }), null)<br/>    })), {})<br/>  })</pre> | n/a | yes |
| observability | Opt-in observability features, see the observability guide | <pre>object({<br/>    control_plane_metrics = optional(bool, false)      # Expose etcd (2381), controller-manager (10257), scheduler (10259) and kube-proxy (10249) metrics on the node network<br/>    metrics_cidrs         = optional(list(string), []) # Extra networks the firewalls let through to the metrics ports. Nodes and pods are always allowed<br/>    log_endpoints         = optional(list(string), []) # Send Talos service and kernel logs as JSON lines, e.g. ["tcp://10.10.100.5:6051"]<br/>    kubelet_server_certs  = optional(bool, false)      # Let kubelets request signed serving certificates. Needs a certificate approver in the cluster<br/>    serial_console        = optional(bool, false)      # Add a serial port to the VMs. Existing VMs need a cold restart<br/>  })</pre> | `{}` | no |
| security | Opt-in security features, see the security guide | <pre>object({<br/>    secure_boot     = optional(bool, false) # UEFI SecureBoot with a virtual TPM. Needs Talos v1.14 or later. Only used when a VM is created<br/>    disk_encryption = optional(bool, false) # Encrypt the STATE and EPHEMERAL partitions. Keys are sealed in the TPM with secure_boot, else derived from the VM's UUID. Only used when a VM is created<br/>    firewall = optional(object({<br/>      talos       = optional(bool, false)      # Enforce the rules on the nodes with the Talos ingress firewall<br/>      proxmox     = optional(bool, false)      # Enforce the rules outside the VMs with the Proxmox firewall. It must also be enabled for the datacenter and the Proxmox nodes<br/>      admin_cidrs = optional(list(string), []) # Networks that may reach the Talos and Kubernetes APIs. Must include the machine that runs Terraform<br/>      pod_cidrs   = optional(list(string), ["10.244.0.0/16"])<br/>      cni_ports = optional(object({ # Ports the CNI uses between nodes. The defaults cover Flannel, Cilium and Calico (VXLAN)<br/>        tcp = optional(list(string), ["179", "4240", "4244", "5473"])<br/>        udp = optional(list(string), ["4789", "6081", "8472", "51871"])<br/>      }), {})<br/>      extra_rules = optional(list(object({<br/>        name     = string<br/>        protocol = optional(string, "tcp")<br/>        ports    = list(string) # Ports or ranges, e.g. ["443", "30000-32767"]<br/>        cidrs    = list(string)<br/>        role     = optional(string, "all") # all, controlplane or worker<br/>      })), [])<br/>    }), {})<br/>  })</pre> | `{}` | no |

## Outputs

| Name | Description |
|------|-------------|
| cluster\_endpoint | Kubernetes API endpoint for the cluster |
| ha\_vip | HA VIP address for the cluster (when HA is enabled) |
| ha\_vip\_enabled | Whether HA VIP is enabled for the cluster |
| installer\_images | Installer image of each node, for manual use with talosctl upgrade |
| kubeconfig | Kubernetes kubeconfig for the cluster. The file itself is in the kubeconfig attribute |
| nodes | All nodes with role, IP address, VM ID, Proxmox node, and the security features they were created with |
| talos\_health | Status of the Kubernetes API. Other resources can depend on it to wait until the API is ready |
| talos\_image\_schematic\_id | ID of the Talos image schematic |
| talosconfig | Talos configuration file for the cluster |
| versions | Talos and Kubernetes versions the nodes are kept at |

## Repo Activity
![Alt](https://repobeats.axiom.co/api/embed/d5c6fd467a9febbf9bea34fbcd6eb31174975075.svg "Repobeats analytics image")
<!-- END_TF_DOCS -->
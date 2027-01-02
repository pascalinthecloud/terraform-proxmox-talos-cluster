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
```

## Requirements

The following requirements are needed by this module:

- terraform (>= 1.11.0)

- http (>= 3.5.0, < 4.0.0)

- proxmox (>= 0.100.0, < 1.0.0)

- talos (>= 0.12.0, < 1.0.0)

## Required Inputs

The following input variables are required:

### cluster

Description: Cluster configuration

Type:

```hcl
object({
    name                              = string                           # The name of the cluster
    kubernetes_version                = string                           # Kubernetes version, e.g. "v1.36.3". Raising it runs a rolling Kubernetes upgrade. On an existing cluster, start with the version it runs today
    config_contract                   = optional(string, "v1.12")        # Talos version whose config format is generated ("v1.12" or "v1.13"). Set it once when the cluster is created; it isn't the installed Talos version
    config_patches                    = optional(list(string), [])       # Patches for the machine configuration of all nodes
    controlplane_config_patches       = optional(list(string), [])       # Patches for controlplane nodes only, applied after config_patches
    worker_config_patches             = optional(list(string), [])       # Patches for worker nodes only, applied after config_patches
    allow_scheduling_on_controlplanes = optional(bool, true)             # Run normal workloads on controlplane nodes
    node                              = string                           # Default Proxmox node for the VMs
    datastore                         = string                           # Default datastore for the VMs
    vm_base_id                        = number                           # First VM ID. Controlplanes count up from it, workers from vm_base_id + 10
    install_disk                      = optional(string, "/dev/sda")     # The disk Talos is installed on
    machine                           = optional(string, "q35")          # QEMU machine type, e.g. "pc-q35-10.1" to pin
    disk_cache                        = optional(string, "writethrough") # QEMU cache mode of the Talos disk. "none" avoids caching twice in the host page cache
    protection                        = optional(bool, true)             # Proxmox refuses to delete protected VMs. Set false (or use a node override) before removing nodes
    reboot_after_update               = optional(bool, false)            # Let the provider reboot VMs for changes that need a cold start. This can reboot all nodes at once
    reset_on_destroy                  = optional(bool, false)            # Wipe Talos and leave etcd when a node is removed. Apply it before you lower a count, and set it back to false right after: a changed IP address also wipes the node
    drain_on_upgrade                  = optional(bool, true)             # Cordon and drain each node before a Talos upgrade reboots it
    api_health_check                  = optional(bool, true)             # Wait for the Kubernetes API on every plan. Set false to plan while the API is down
    ip_base_offset                    = optional(number, 10)             # Offset of the first controlplane IP in network.cidr
    ha_vip                            = optional(string, null)           # Virtual IP of the Kubernetes API, used with more than one controlplane. null = last IP before the workers
    ha_vip_interface                  = optional(string, "eth0")         # Network interface of the nodes, also used for the virtual IP
  })
```

### controlplane

Description: Specification of controlplane nodes. Override keys are "controlplane-1", "controlplane-2", ...

Type:

```hcl
object({
    count = number # 1, 3 or 5
    specs = object({
      cpu    = number
      memory = number
      disk   = number
    })
    overrides = optional(map(object({
      datastore       = optional(string, null)
      vm_id           = optional(number, null)
      node            = optional(string, null) # Changing it migrates the VM
      cpu             = optional(number, null)
      memory          = optional(number, null)
      disk            = optional(number, null)
      install_disk    = optional(string, null)
      machine         = optional(string, null)
      protection      = optional(bool, null)
      secure_boot     = optional(bool, null) # Only used when the VM is created
      disk_encryption = optional(bool, null) # Only used when the VM is created
      network = optional(object({
        ip_address = string
        cidr       = string
        gateway    = string
        vlan_id    = optional(number, null) # null = network.vlan_id
      }), null)
    })), {})
  })
```

### image

Description: Talos image configuration. Raising the version upgrades the running nodes, see the upgrade guide

Type:

```hcl
object({
    version           = string                                        # Talos version, e.g. "v1.14.9"
    extensions        = list(string)                                  # Names of official system extensions. Include "qemu-guest-agent" so Proxmox can see and shut down the nodes
    extra_kernel_args = optional(list(string), [])                    # Kernel arguments built into the image. net.ifnames=0 is added on its own if cluster.ha_vip_interface is an eth interface
    factory_url       = optional(string, "https://factory.talos.dev") # Image factory
    arch              = optional(string, "amd64")
    platform          = optional(string, "nocloud")
    proxmox_datastore = optional(string, "local") # Datastore for the downloaded images. Its content types must include "import"
  })
```

### network

Description: Network configuration for nodes

Type:

```hcl
object({
    bridge      = optional(string, "vmbr0") # Proxmox bridge of the network interface
    cidr        = string
    gateway     = string
    dns_servers = list(string)
    vlan_id     = optional(number, null)
  })
```

### worker

Description: Specification of worker nodes. Override keys are "worker-1", "worker-2", ...

Type:

```hcl
object({
    count = number
    specs = object({
      ip_offset = optional(number, 10) # Offset of the first worker IP from the first controlplane IP
      cpu       = number
      memory    = number
      disk      = number
    })
    overrides = optional(map(object({
      datastore       = optional(string, null)
      vm_id           = optional(number, null)
      node            = optional(string, null) # Changing it migrates the VM
      cpu             = optional(number, null)
      memory          = optional(number, null)
      disk            = optional(number, null)
      install_disk    = optional(string, null)
      machine         = optional(string, null)
      protection      = optional(bool, null)
      secure_boot     = optional(bool, null) # Only used when the VM is created
      disk_encryption = optional(bool, null) # Only used when the VM is created
      network = optional(object({
        ip_address = string
        cidr       = string
        gateway    = string
        vlan_id    = optional(number, null) # null = network.vlan_id
      }), null)
    })), {})
  })
```

## Optional Inputs

The following input variables are optional (have default values):

### observability

Description: Opt-in observability features, see the observability guide

Type:

```hcl
object({
    control_plane_metrics = optional(bool, false)      # Expose etcd (2381), controller-manager (10257), scheduler (10259) and kube-proxy (10249) metrics on the node network
    metrics_cidrs         = optional(list(string), []) # Extra networks the firewalls let through to the metrics ports. Nodes and pods are always allowed
    log_endpoints         = optional(list(string), []) # Send Talos service and kernel logs as JSON lines, e.g. ["tcp://10.10.100.5:6051"]
    kubelet_server_certs  = optional(bool, false)      # Let kubelets request signed serving certificates. Needs a certificate approver in the cluster
    serial_console        = optional(bool, false)      # Add a serial port to the VMs. Existing VMs need a cold restart
  })
```

Default: `{}`

### security

Description: Opt-in security features, see the security guide

Type:

```hcl
object({
    secure_boot     = optional(bool, false) # UEFI SecureBoot with a virtual TPM. Needs Talos v1.14 or later. Only used when a VM is created
    disk_encryption = optional(bool, false) # Encrypt the STATE and EPHEMERAL partitions. Keys are sealed in the TPM with secure_boot, else derived from the VM's UUID. Only used when a VM is created
    firewall = optional(object({
      talos       = optional(bool, false)      # Enforce the rules on the nodes with the Talos ingress firewall
      proxmox     = optional(bool, null)       # Enforce the rules outside the VMs with the Proxmox firewall. It must also be enabled for the datacenter and the Proxmox nodes. false turns it off again, null doesn't manage it
      admin_cidrs = optional(list(string), []) # Networks that may reach the Talos and Kubernetes APIs. Must include the machine that runs Terraform
      pod_cidrs   = optional(list(string), ["10.244.0.0/16"])
      cni_ports = optional(object({ # Ports the CNI uses between nodes. The defaults cover Flannel, Cilium and Calico (VXLAN)
        tcp = optional(list(string), ["179", "4240", "4244", "5473"])
        udp = optional(list(string), ["4789", "6081", "8472", "51871"])
      }), {})
      extra_rules = optional(list(object({
        name     = string
        protocol = optional(string, "tcp")
        ports    = list(string) # Ports or ranges, e.g. ["443", "30000-32767"]
        cidrs    = list(string)
        role     = optional(string, "all") # all, controlplane or worker
      })), [])
    }), {})
  })
```

Default: `{}`

## Outputs

The following outputs are exported:

### cluster\_endpoint

Description: Kubernetes API endpoint for the cluster

### ha\_vip

Description: HA VIP address for the cluster (when HA is enabled)

### ha\_vip\_enabled

Description: Whether HA VIP is enabled for the cluster

### installer\_images

Description: Installer image of each node, for manual use with talosctl upgrade

### kubeconfig

Description: Kubernetes kubeconfig for the cluster. The file itself is in the kubeconfig attribute

### nodes

Description: All nodes with role, IP address, VM ID, Proxmox node, and the security features they were created with

### talos\_health

Description: Status of the Kubernetes API. Other resources can depend on it to wait until the API is ready

### talos\_image\_schematic\_id

Description: ID of the Talos image schematic

### talosconfig

Description: Talos configuration file for the cluster

### versions

Description: Talos and Kubernetes versions the nodes are kept at

## Repo Activity
![Alt](https://repobeats.axiom.co/api/embed/d5c6fd467a9febbf9bea34fbcd6eb31174975075.svg "Repobeats analytics image")
<!-- END_TF_DOCS -->
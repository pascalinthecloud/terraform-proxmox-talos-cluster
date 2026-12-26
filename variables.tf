variable "cluster" {
  description = "Cluster configuration"
  type = object({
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

  validation {
    condition     = can(regex("^[a-zA-Z0-9-]+$", var.cluster.name))
    error_message = "cluster.name must only contain letters, numbers, and dashes (-)."
  }

  validation {
    condition     = can(regex("^v1\\.[0-9]+\\.[0-9]+$", var.cluster.kubernetes_version))
    error_message = "cluster.kubernetes_version must be a full version like \"v1.36.3\"."
  }

  validation {
    condition     = contains(["v1.12", "v1.13"], var.cluster.config_contract)
    error_message = "cluster.config_contract must be \"v1.12\" or \"v1.13\". Newer contracts split the machine config into documents that conflict with the fields this module and most config patches set. This doesn't limit the Talos version you can install."
  }

  validation {
    condition     = contains(["none", "writethrough", "writeback", "unsafe", "directsync"], var.cluster.disk_cache)
    error_message = "cluster.disk_cache must be one of: none, writethrough, writeback, unsafe, directsync."
  }

  validation {
    condition     = var.cluster.ha_vip == null || can(cidrhost("${var.cluster.ha_vip}/32", 0))
    error_message = "cluster.ha_vip must be an IPv4 address."
  }
}

variable "image" {
  description = "Talos image configuration. Raising the version upgrades the running nodes, see the upgrade guide"
  type = object({
    version           = string                                        # Talos version, e.g. "v1.14.9"
    extensions        = list(string)                                  # Names of official system extensions. Include "qemu-guest-agent" so Proxmox can see and shut down the nodes
    extra_kernel_args = optional(list(string), [])                    # Kernel arguments built into the image. net.ifnames=0 is added on its own if cluster.ha_vip_interface is an eth interface
    factory_url       = optional(string, "https://factory.talos.dev") # Image factory
    arch              = optional(string, "amd64")
    platform          = optional(string, "nocloud")
    proxmox_datastore = optional(string, "local") # Datastore for the downloaded images. Its content types must include "import"
  })

  validation {
    condition     = can(regex("^v1\\.[0-9]+\\.[0-9]+$", var.image.version)) && try(tonumber(split(".", var.image.version)[1]) >= 12, false)
    error_message = "image.version must be a full Talos version like \"v1.14.9\", v1.12.0 or later."
  }

  validation {
    condition     = can(regex("^https?://[^/]+$", var.image.factory_url))
    error_message = "image.factory_url must be a URL without a path or trailing slash, like \"https://factory.talos.dev\"."
  }
}

variable "network" {
  description = "Network configuration for nodes"
  type = object({
    bridge      = optional(string, "vmbr0") # Proxmox bridge of the network interface
    cidr        = string
    gateway     = string
    dns_servers = list(string)
    vlan_id     = optional(number, null)
  })

  validation {
    condition     = can(cidrhost(var.network.cidr, 0))
    error_message = "network.cidr must be an IPv4 network like \"10.10.100.0/24\"."
  }
}

variable "controlplane" {
  description = "Specification of controlplane nodes. Override keys are \"controlplane-1\", \"controlplane-2\", ..."
  type = object({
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

  validation {
    condition     = var.controlplane.count >= 1 && var.controlplane.count <= 5 && floor(var.controlplane.count) == var.controlplane.count
    error_message = "controlplane.count must be between 1 and 5. etcd gets slower, not safer, with more members."
  }

  validation {
    condition     = alltrue([for name in keys(var.controlplane.overrides) : contains([for i in range(var.controlplane.count) : "controlplane-${i + 1}"], name)])
    error_message = "controlplane.overrides has a key without a matching node. Valid keys are controlplane-1 to controlplane-${var.controlplane.count}."
  }
}

variable "worker" {
  description = "Specification of worker nodes. Override keys are \"worker-1\", \"worker-2\", ..."
  type = object({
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

  validation {
    condition     = var.worker.count >= 0 && floor(var.worker.count) == var.worker.count
    error_message = "worker.count must be 0 or a positive whole number."
  }

  validation {
    condition     = alltrue([for name in keys(var.worker.overrides) : contains([for i in range(var.worker.count) : "worker-${i + 1}"], name)])
    error_message = "worker.overrides has a key without a matching node. Valid keys are worker-1 to worker-${var.worker.count}."
  }
}

variable "security" {
  description = "Opt-in security features, see the security guide"
  type = object({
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
  default = {}

  validation {
    condition     = !(var.security.firewall.talos || coalesce(var.security.firewall.proxmox, false)) || length(var.security.firewall.admin_cidrs) > 0
    error_message = "security.firewall.admin_cidrs must not be empty when a firewall is enabled. Without it, you and Terraform would be locked out of the cluster."
  }

  validation {
    condition = alltrue([
      for cidr in concat(var.security.firewall.admin_cidrs, var.security.firewall.pod_cidrs, flatten(var.security.firewall.extra_rules[*].cidrs)) : can(cidrhost(cidr, 0))
    ])
    error_message = "All firewall networks must be in CIDR notation, like \"10.0.0.0/24\" or \"10.0.0.5/32\"."
  }

  validation {
    condition = alltrue([
      for port in flatten([var.security.firewall.cni_ports.tcp, var.security.firewall.cni_ports.udp, var.security.firewall.extra_rules[*].ports]) : can(regex("^[0-9]+(-[0-9]+)?$", port))
    ])
    error_message = "Firewall ports must be a port or a range, like \"443\" or \"30000-32767\"."
  }

  validation {
    condition = alltrue([
      for rule in var.security.firewall.extra_rules : contains(["tcp", "udp"], rule.protocol) && contains(["all", "controlplane", "worker"], rule.role) && can(regex("^[a-z0-9-]+$", rule.name))
    ])
    error_message = "Extra firewall rules need a name with lowercase letters, numbers and dashes, protocol \"tcp\" or \"udp\", and role \"all\", \"controlplane\" or \"worker\"."
  }

  validation {
    condition     = length(distinct(var.security.firewall.extra_rules[*].name)) == length(var.security.firewall.extra_rules)
    error_message = "Every rule in security.firewall.extra_rules needs its own name, because Talos merges rules with the same name. Use names like \"dns-tcp\" and \"dns-udp\"."
  }
}

variable "observability" {
  description = "Opt-in observability features, see the observability guide"
  type = object({
    control_plane_metrics = optional(bool, false)      # Expose etcd (2381), controller-manager (10257), scheduler (10259) and kube-proxy (10249) metrics on the node network
    metrics_cidrs         = optional(list(string), []) # Extra networks the firewalls let through to the metrics ports. Nodes and pods are always allowed
    log_endpoints         = optional(list(string), []) # Send Talos service and kernel logs as JSON lines, e.g. ["tcp://10.10.100.5:6051"]
    kubelet_server_certs  = optional(bool, false)      # Let kubelets request signed serving certificates. Needs a certificate approver in the cluster
    serial_console        = optional(bool, false)      # Add a serial port to the VMs. Existing VMs need a cold restart
  })
  default = {}

  validation {
    condition     = alltrue([for endpoint in var.observability.log_endpoints : can(regex("^(tcp|udp)://[^/:]+:[0-9]+/?$", endpoint))])
    error_message = "observability.log_endpoints must look like \"tcp://10.10.100.5:6051\" or \"udp://10.10.100.5:6051\"."
  }

  validation {
    condition     = alltrue([for cidr in var.observability.metrics_cidrs : can(cidrhost(cidr, 0))])
    error_message = "observability.metrics_cidrs must be in CIDR notation, like \"10.0.0.0/24\"."
  }
}

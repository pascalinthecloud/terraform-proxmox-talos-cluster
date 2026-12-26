variable "nodes" {
  description = "The VMs to create, by name"
  type = map(object({
    vm_id       = number
    node        = string
    datastore   = string
    cpu         = number
    memory      = number
    disk        = number
    machine     = string
    protection  = bool
    address     = string
    gateway     = string
    vlan_id     = number
    secure_boot = bool
    disk_marker = string
    image_id    = string
  }))
}

variable "settings" {
  description = "Settings shared by all VMs"
  type = object({
    cluster_name        = string
    bridge              = string
    dns_servers         = list(string)
    disk_cache          = string
    reboot_after_update = bool
    guest_agent         = bool
    serial_console      = bool
  })
}

variable "firewall" {
  description = "Proxmox firewall of the VMs. Traffic that matches no rule is dropped. Without managed, the module leaves the firewall settings of the VMs alone"
  type = object({
    managed = bool
    enabled = bool
    rules = list(object({
      comment = string
      proto   = optional(string)
      dport   = optional(string)
      source  = optional(string)
    }))
  })
}

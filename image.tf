data "talos_image_factory_extensions_versions" "this" {
  talos_version = var.image.version
  filters = {
    names = var.image.extensions
  }

  lifecycle {
    # The factory ignores names it doesn't know. Without this check, a typo would
    # silently build an image that lacks the extension.
    postcondition {
      condition = alltrue([
        for name in var.image.extensions : anytrue([for extension in coalesce(self.extensions_info, []) : strcontains(extension.name, name)])
      ])
      error_message = "Not every name in image.extensions exists for Talos ${var.image.version}. Found: ${join(", ", [for extension in coalesce(self.extensions_info, []) : extension.name])}."
    }
  }
}

# The schematic ID is a hash of this content. Changing how it is built changes
# the ID, and with it the installer image of every node.
resource "talos_image_factory_schematic" "this" {
  schematic = yamlencode({
    customization = {
      systemExtensions = {
        officialExtensions = data.talos_image_factory_extensions_versions.this.extensions_info[*].name
      }
      extraKernelArgs = local.kernel_args
    }
  })
}

locals {
  # Without net.ifnames=0 the interface is called something like ens18, and a node
  # that is configured for eth0 loses its network after the next upgrade.
  needs_ifnames = startswith(var.cluster.ha_vip_interface, "eth") && !anytrue([for arg in var.image.extra_kernel_args : startswith(arg, "net.ifnames=")])
  kernel_args   = concat(local.needs_ifnames ? ["net.ifnames=0"] : [], var.image.extra_kernel_args)

  schematic_id = talos_image_factory_schematic.this.id
  image_url    = "${var.image.factory_url}/image/${local.schematic_id}/${var.image.version}/${var.image.platform}-${var.image.arch}"
  # The schematic is part of the name, so clusters with different extensions
  # can share a Proxmox node without overwriting each other's image.
  image_name = "talos-${var.image.version}-${substr(local.schematic_id, 0, 8)}"

  installer_registry = split("://", var.image.factory_url)[1]
  installer_image = {
    default     = "${local.installer_registry}/${var.image.platform}-installer/${local.schematic_id}:${var.image.version}"
    secure_boot = "${local.installer_registry}/${var.image.platform}-installer-secureboot/${local.schematic_id}:${var.image.version}"
  }

  guest_agent = anytrue([for name in var.image.extensions : strcontains(name, "qemu-guest-agent")])
}

# The boot image of new VMs, once per Proxmox node. Proxmox imports images of the
# content type "import" through its API, so Terraform needs no SSH access.
resource "proxmox_download_file" "this" {
  for_each = toset(concat([var.cluster.node], [for node in local.nodes : node.node if !node.wants_secure_boot]))

  node_name           = each.key
  content_type        = "import"
  datastore_id        = var.image.proxmox_datastore
  file_name           = "${local.image_name}.qcow2"
  url                 = "${local.image_url}.qcow2"
  overwrite           = false
  overwrite_unmanaged = true # take over an image that already exists, for example after the state was rebuilt
}

resource "proxmox_download_file" "secure_boot" {
  for_each = toset([for node in local.nodes : node.node if node.wants_secure_boot])

  node_name           = each.key
  content_type        = "import"
  datastore_id        = var.image.proxmox_datastore
  file_name           = "${local.image_name}-secureboot.qcow2"
  url                 = "${local.image_url}-secureboot.qcow2"
  overwrite           = false
  overwrite_unmanaged = true
}

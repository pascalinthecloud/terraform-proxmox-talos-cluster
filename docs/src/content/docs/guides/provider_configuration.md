---
title: Prepare Proxmox
description: Create the API token and allow image imports.
---

You need Proxmox VE 8.4 or later. The module only talks to the Proxmox API. It needs no SSH access to your Proxmox nodes.

## 1. Allow image imports

The module downloads the Talos image to a datastore and imports it from there. Proxmox only allows this on datastores with the content type **Import**, which is off by default.

Open **Datacenter → Storage**, edit the datastore (`local`, unless you set `image.proxmox_datastore`) and add **Import** to its content types.

## 2. Create an API token

Run these commands as root on a Proxmox node:

```sh
pveum user add terraform@pve

pveum role add Terraform -privs "Datastore.Allocate Datastore.AllocateSpace Datastore.AllocateTemplate Datastore.Audit SDN.Use Sys.Audit Sys.Modify VM.Allocate VM.Audit VM.Config.CDROM VM.Config.CPU VM.Config.Cloudinit VM.Config.Disk VM.Config.HWType VM.Config.Memory VM.Config.Network VM.Config.Options VM.GuestAgent.Audit VM.Migrate VM.PowerMgmt"

pveum aclmod / -user terraform@pve -role Terraform
pveum user token add terraform@pve provider --privsep=0
```

On Proxmox VE 8, replace `VM.GuestAgent.Audit` with `VM.Monitor`.

The role leaves out privileges the module doesn't use. In particular, don't add `Permissions.Modify` or `User.Modify`: with them, a stolen token could give itself full control. If Proxmox refuses a request, its error names the missing privilege.

## 3. Configure the provider

```hcl
variable "proxmox_api_token" {
  type      = string
  sensitive = true
}

provider "proxmox" {
  endpoint  = "https://pve01.example.com:8006/"
  api_token = var.proxmox_api_token # terraform@pve!provider=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
}
```

Set the token with the environment variable `TF_VAR_proxmox_api_token`, so it never ends up in your repository.

If you use a self-signed certificate, add its CA to the machine that runs Terraform. `insecure = true` turns the check off and exposes the token to anyone on the network path.

Next: [create a cluster](../setup/).

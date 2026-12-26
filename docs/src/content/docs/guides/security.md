---
title: Security
description: SecureBoot, disk encryption, firewalls, and what is protected by default.
---

## On by default

- Terraform uses the Proxmox API only. No SSH access and no `sudo` rules on the Proxmox nodes.
- Proxmox refuses to delete the VMs (`cluster.protection`), and Terraform refuses to destroy the cluster secrets.
- The kubeconfig that drains nodes during upgrades never ends up in the Terraform state.

The rest is opt-in, because it needs something from your environment.

```hcl
security = {
  secure_boot     = true
  disk_encryption = true
  firewall = {
    talos       = true
    proxmox     = true
    admin_cidrs = ["10.0.10.0/24"]
  }
}
```

## SecureBoot and disk encryption

| Setting | What it does |
|---|---|
| `secure_boot` | The VM only boots images signed by the image factory. Adds a UEFI and a virtual TPM. Needs Talos v1.14 or later. |
| `disk_encryption` | Encrypts the partitions with the machine config, etcd and all pod data. |

Use both together. The disk keys are then sealed in the virtual TPM, and the TPM only releases them if the boot chain is unchanged.

Encryption without SecureBoot derives the key from the ID of the VM. Everyone who can see the VM's settings can calculate it, so this only helps with disks you throw away or send in for repair.

Know the limits: Proxmox stores the virtual TPM next to the disk. Someone who controls your Proxmox node or has a full backup of the VM has both. Encrypt your backups too.

### Existing nodes

Both settings only apply to new VMs. An existing node wouldn't boot anymore if they changed, so the module leaves it as it is and shows a warning with the names of these nodes. [Replace them one by one](../operations/#replace-a-node) to change them.

The `nodes` output shows what each node uses. Ask the node itself with:

```sh
talosctl --nodes 10.10.100.20 get securitystate
```

## Firewalls

Both firewalls use the same rules and block all other incoming traffic:

- `talos` runs on the nodes. It needs nothing from Proxmox. It doesn't cover NodePorts if Cilium replaces kube-proxy: Cilium answers them before the firewall sees the traffic. Use the Proxmox firewall or Cilium network policies for those.
- `proxmox` runs outside of the VMs, so it still works if a node is compromised.

| Traffic | Allowed from |
|---|---|
| Talos API (50000), Kubernetes API (6443) | `admin_cidrs`, nodes, pods |
| etcd (2379-2380) | controlplanes |
| Talos trustd (50001) | nodes |
| kubelet (10250) | nodes, pods |
| CNI ports | nodes |
| Metrics, if [enabled](../observability/#control-plane-metrics) | `metrics_cidrs`, nodes, pods |

### Before you turn them on

1. **Put the machine that runs Terraform in `admin_cidrs`.** Without it, you lock yourself out.
2. **Set `pod_cidrs` and `cni_ports`** if you don't use the defaults. The defaults fit Flannel, Cilium and Calico with VXLAN. IPv4 and IPv6 networks both work.
3. **Open the ports of your apps** with `extra_rules`. NodePorts, load balancer IPs, ingress controllers with host network and monitoring agents are blocked otherwise. Every rule needs its own name:

   ```hcl
   extra_rules = [
     { name = "ingress", ports = ["80", "443"], cidrs = ["0.0.0.0/0"], role = "worker" },
     { name = "node-exporter", ports = ["9100"], cidrs = ["10.10.100.0/24", "10.244.0.0/16"] },
   ]
   ```

4. **For the Proxmox firewall,** also enable the firewall for the datacenter and the Proxmox nodes. Until then, Proxmox ignores the rules of the VMs. Careful: this also protects the Proxmox nodes themselves. Allow your own access to port 8006 and 22 there first.

On an existing cluster, start with the Proxmox firewall. You can turn it off in the Proxmox web interface if something is missing.

### Turn the Proxmox firewall off

Set `proxmox = false` and apply. This keeps the rules and only switches the firewall off. After that you can remove the setting, and Terraform deletes the rules.

Don't remove the setting while the firewall is on. Proxmox would keep blocking traffic after the rules are gone, until Terraform has updated the VM.

### Locked out?

- **Proxmox firewall:** open the VM in Proxmox, **Firewall → Options**, and disable it. Fix the rules, then apply.
- **Talos firewall:** run Terraform from an allowed address. Nodes and pods are always allowed to reach the Talos API.

## Give other people access

Don't share the kubeconfig or the talosconfig. Both are certificates with full access, and Kubernetes can't revoke certificates. Connect Kubernetes to your login service with [OIDC](https://kubernetes.io/docs/reference/access-authn-authz/authentication/#openid-connect-tokens), and give people only the permissions they need.

The Terraform state has the same power as these files, see [Protect the Terraform state](../setup/#protect-the-terraform-state).

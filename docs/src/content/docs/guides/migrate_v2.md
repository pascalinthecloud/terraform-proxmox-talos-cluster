---
title: Migrate from v1 to v2
description: Update an existing cluster to version 2 of this module.
---

Version 2 takes over your existing cluster. VMs, addresses and cluster secrets stay the same, and no node is recreated.

What you get: Terraform upgrades Talos and Kubernetes now, SSH access to Proxmox is no longer needed, and there are new [security](../security/) and [observability](../observability/) features.

## Before you start

- **Terraform 1.11** or later, **Proxmox VE 8.4** or later, and **Talos v1.12** or later on every node. Upgrade older nodes with `talosctl` first.
- Update to **v1.0.10** of this module and apply until `terraform plan` shows no changes.
- Allow the content type **Import** on your image datastore, see [Prepare Proxmox](../provider_configuration/#1-allow-image-imports).
- Save a copy of the state and a snapshot of etcd. Both contain secrets.

  ```sh
  terraform state pull > before-v2.tfstate
  talosctl --nodes 10.10.100.10 etcd snapshot etcd.db
  ```

## 1. Write down what runs today

Version 2 brings every node to the versions in your code. **If they don't match what is running, the migration upgrades or downgrades your nodes.**

```sh
kubectl get nodes -o wide                       # Kubernetes and Talos versions
talosctl --nodes 10.10.100.10 get extensions    # extensions, and the ID of the schematic
```

All nodes should run the same versions. Compare the ID of the schematic with `terraform output talos_image_schematic_id` if you have that output. If it differs, the nodes have other extensions than your code, and the migration will install yours.

## 2. Change your code

```hcl
module "k8s_cluster" {
  source = "git::https://github.com/pascalinthecloud/terraform-proxmox-talos-cluster.git?ref=v2.0.0"

  cluster = {
    # ...
    kubernetes_version = "v1.35.0" # new and required: the version that runs today
    config_contract    = "v1.12"   # see the table
  }

  image = {
    version = "v1.12.7" # the version that runs today
    # ...
  }
}
```

If you didn't set `config_contract` before, pick it by the version of the `siderolabs/talos` provider in your `.terraform.lock.hcl`:

| Provider | `config_contract` |
|---|---|
| 0.10 | `v1.12` (the default) |
| 0.11 | `v1.13` |

Also check these changes:

| Change | What to do |
|---|---|
| `gateway` and `vlan_id` in node overrides work now. Version 1 ignored them and used the values from `network`. | Remove them, or make sure they are right. The node loses its network if they are wrong. |
| Overrides for nodes that don't exist are an error. | Remove them. |
| `cluster.reboot_after_update` is `false` by default. | Nothing. Terraform no longer restarts VMs on its own. |
| `cluster.protection` is `true` by default. | Turn it off before you delete VMs. |
| `cluster.kubernetes_version` sets the Kubernetes version. | Remove the Kubernetes images from your `config_patches`, see below. |
| The output `talos_health` has the attributes `url`, `status_code` and `ready`. | Change your code if you read other attributes. |
| The provider versions went up. | Raise the limits in your `required_providers`: `bpg/proxmox` 0.100, `siderolabs/talos` 0.12. |

:::danger[Remove pinned Kubernetes images]
Look for `image:` lines with `kubelet`, `kube-apiserver`, `kube-controller-manager`, `kube-scheduler` or `kube-proxy` in your `config_patches`, and remove them:

```yaml
machine:
  kubelet:
    image: ghcr.io/siderolabs/kubelet:v1.35.0 # remove
```

Your patches win over `cluster.kubernetes_version`. After a Kubernetes upgrade, the next change to the machine config would put every node back on the old version, all at once. So the plan fails as soon as an image has another version than `kubernetes_version`.

Removing them restarts nothing, as long as `kubernetes_version` is the version that runs today.
:::

Don't turn on new features yet. Finish the migration first.

## 3. Check the plan

```sh
terraform init -upgrade
terraform plan
```

This is what you should see:

- VMs **moved** and updated in place, for example with `protection = true`
- image files **replaced**
- `talos_machine` for each node and one `talos_cluster` **created**
- `talos_machine_configuration_apply` and `talos_machine_bootstrap` **no longer managed**

**Stop if the plan destroys or replaces a VM or `talos_machine_secrets`.** Nothing has changed yet, so you can go back to v1.0.10. Please open an issue with the plan.

## 4. Apply

```sh
terraform apply -parallelism=1
```

Each node gets its configuration again. Talos versions before v1.14 can reboot when it changed, and `-parallelism=1` makes sure that this happens to one node at a time.

Use this command for the migration, not the upgrade script. The script refuses to run before the migration is done.

## 5. Finish

1. `terraform plan` shows no more changes.
2. `talosctl --nodes 10.10.100.10 health` succeeds.
3. Remove the SSH user, its `sudo` rules and the `ssh` block of the provider, if nothing else uses them. The rules that the old guide recommended allow full control over the Proxmox node.
4. Create a [smaller role](../provider_configuration/#2-create-an-api-token) for the API token.

From now on, [upgrade](../upgrade_talos/) with the script.

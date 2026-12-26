---
title: Change, replace and remove nodes
description: Everyday changes to a running cluster.
---

The examples use a module block with the name `k8s_cluster`.

## Changes that need a restart

CPU, memory, the machine type and the serial console only change after a cold restart. A reboot from inside the VM isn't enough. Terraform doesn't restart the VMs itself, because it could restart all of them at once. It prints a warning, and you restart the nodes one by one:

```sh
kubectl drain worker-1 --ignore-daemonsets --delete-emptydir-data
qm shutdown 710 && qm start 710 # on the Proxmox node
kubectl uncordon worker-1
```

Disks grow without a restart, but not in the same apply as one of the changes above. They can't shrink.

## Move a VM

Change `node` in the override. Proxmox migrates the VM and keeps its disk.

## Add nodes

Raise `worker.count` or `controlplane.count` and apply.

## Remove a worker

Nodes are removed from the end: lowering `worker.count` from 3 to 2 removes `worker-3`.

1. Allow it to be deleted, and let it clean up after itself:

   ```hcl
   cluster = {
     # ...
     reset_on_destroy = true
   }
   worker = {
     count = 3
     # ...
     overrides = {
       "worker-3" = { protection = false }
     }
   }
   ```

2. Run `terraform apply`. Terraform uses the settings of the last apply when it destroys something, so this has to come first.
3. Lower `count`, remove the override, and apply again.
4. Remove the node from Kubernetes: `kubectl delete node worker-3`
5. Set `reset_on_destroy` back to `false` and apply. Don't skip this: as long as it is `true`, [changing an IP address](#change-an-ip-address) also wipes the node.

Remove controlplanes the same way, one at a time. Wait until `talosctl etcd members` shows that the node has left etcd.

## Replace a node

You replace a node to turn on [SecureBoot or disk encryption](../security/#secureboot-and-disk-encryption), or when its VM is broken. The data on its disk is lost, so replicated storage must be in sync first.

1. Set `reset_on_destroy = true` and `protection = false` for the node as above, and apply.

   If the node is already dead, leave `reset_on_destroy` at `false`. For a dead controlplane, also remove it from etcd: `talosctl --nodes 10.10.100.11 etcd remove-member <ID>`, with the address of a working controlplane.

2. Replace the VM and its configuration together:

   ```sh
   terraform apply \
     -replace='module.k8s_cluster.module.worker_vms.proxmox_virtual_environment_vm.this["worker-1"]' \
     -replace='module.k8s_cluster.talos_machine.worker["worker-1"]'
   ```

   For a controlplane, use `module.controlplane_vms` and `talos_machine.controlplane_1["controlplane-1"]`.

3. Wait until the cluster is healthy before you replace the next one: `talosctl --nodes 10.10.100.10 health`
4. Undo the settings from step 1.

## Change an IP address

A running node doesn't take over a new address. If you only change `ip_address` in the override and apply, Terraform waits for the new address, where nothing answers. With `reset_on_destroy = true`, it also wipes the node first.

So [replace the node](#replace-a-node) instead, and change `ip_address` together with step 2.

## A new VM fails halfway

If Proxmox can't finish a new VM, for example because there isn't enough memory to start it, Terraform wants to replace it on the next apply. That fails, because the VM is already protected against deletion. `protection = false` doesn't help here, since Terraform deletes the VM without updating it first.

Make sure it is the new VM and not a running node. Then fix the cause, remove the protection on the Proxmox node, and apply again:

```sh
qm set 712 --protection 0
terraform apply
```

## Restore etcd

If most controlplanes are lost for good, restore a snapshot as described in the [Talos documentation](https://docs.siderolabs.com/talos/latest/build-and-extend-talos/cluster-operations-and-maintenance/disaster-recovery). The secrets of the cluster are in the Terraform state, so new nodes accept the old snapshot.

## Work around a node that is down

Terraform waits for a node that doesn't answer, then warns and continues. If you don't want to wait, plan with `-refresh=false`.

If a whole Proxmox node is down, a normal plan fails, because Terraform can't read the VMs and images on it. `-refresh=false` works here too. It uses the last known state, so only change what doesn't touch that node.

## Delete the cluster

Terraform refuses to destroy the cluster secrets, because that can't be undone. To delete everything:

```sh
# 1. Set cluster.protection = false, then:
terraform apply

# 2. Let go of the secrets
terraform state rm 'module.k8s_cluster.talos_machine_secrets.this'

# 3. Delete the VMs
terraform destroy -refresh=false
```

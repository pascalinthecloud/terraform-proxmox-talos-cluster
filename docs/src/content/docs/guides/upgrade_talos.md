---
title: Upgrade Talos and Kubernetes
description: Upgrade the cluster node by node.
---

You upgrade by raising a version in your Terraform code. The module comes with a script that then upgrades one node at a time.

## Do I need the script?

A plain `terraform apply` upgrades the controlplanes one after the other, because the module chains them. An error stops the chain.

Workers are different: Terraform upgrades several at once. `-parallelism=1` slows this down, but Terraform continues with the next worker after one failed, and it doesn't check the cluster in between. The script does both, so use it for upgrades.

## Before you start

- Read the release notes of [Talos](https://github.com/siderolabs/talos/releases) and [Kubernetes](https://kubernetes.io/releases/).
- Check that the versions [support each other](https://docs.siderolabs.com/talos/latest/getting-started/support-matrix).
- Go up one minor version at a time. The script refuses to skip one.
- Remove Kubernetes images such as `machine.kubelet.image` from your `config_patches`. The plan [fails otherwise](../migrate_v2/#2-change-your-code).
- Take a snapshot of etcd: `talosctl --nodes 10.10.100.10 etcd snapshot etcd.db`

You need `terraform`, `jq` and `talosctl`. Use a `talosctl` version that matches the new Talos version.

## Upgrade

1. Raise `image.version`, `cluster.kubernetes_version` or both. Changed extensions and kernel arguments are rolled out the same way.

   Don't change anything else that ends up in the machine config at the same time, such as `config_patches`. A new config brings the new Kubernetes version to the node right away, instead of step by step. The script refuses this combination, a plain `terraform apply` doesn't. The same goes for new nodes: add them before or after a Kubernetes upgrade.

2. Look at what will happen. The path contains the name of your module block, here `k8s_cluster`:

   ```sh
   .terraform/modules/k8s_cluster/scripts/upgrade.sh --dry-run
   ```

3. Run it without `--dry-run`:

   ```sh
   .terraform/modules/k8s_cluster/scripts/upgrade.sh
   ```

The script checks the cluster, upgrades the controlplanes, then the workers, then Kubernetes. Each node is drained, upgraded, rebooted and uncordoned. Before it continues, `talosctl health` has to succeed.

With several controlplanes, expect the virtual IP to stop answering for less than a minute during a Kubernetes upgrade. It stays on its node while the API server there restarts. Inside the cluster, clients that use KubePrism (`localhost:7445`) can switch to another API server.

Data on the nodes is kept. You don't need the `--preserve` option of `talosctl` anymore.

### Options

| Option | Use it to |
|---|---|
| `--health-cmd CMD` | add your own check after each node, see below |
| `--health-timeout S` | wait longer than 600 seconds for a healthy cluster |
| `--yes` | skip the confirmation, for example in CI |
| `--module ADDRESS` | pick one of several clusters |
| `--force` | allow downgrades and skipped minor versions |
| `-- ARGUMENTS` | pass arguments to `terraform plan`, for example `-- -var-file=prod.tfvars` |

### Wait for storage

If you run replicated storage, the next node must not reboot before the volumes are in sync again. `talosctl health` doesn't know about them, so add a check:

```sh
# Longhorn: no volume is degraded
.terraform/modules/k8s_cluster/scripts/upgrade.sh --health-cmd \
  "kubectl -n longhorn-system get volumes.longhorn.io -o json | jq -e 'all(.items[]; .status.robustness != \"degraded\")'"

# Rook Ceph
.terraform/modules/k8s_cluster/scripts/upgrade.sh --health-cmd \
  "kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph health | grep -q HEALTH_OK"
```

## If it stops

The script stops at the first problem and leaves the other nodes alone. Fix the cause, uncordon the node if it is still cordoned (`kubectl uncordon worker-1`), and run it again. It continues with the nodes that are still on the old version.

- **A node doesn't drain:** usually a PodDisruptionBudget doesn't allow another pod to stop. Check it with `kubectl get pdb -A`. As a last resort, set `cluster.drain_on_upgrade = false`.
- **A node doesn't come back:** look at its console in Proxmox, or run `talosctl --nodes 10.10.100.20 dmesg`.
- **The new version doesn't work:** `talosctl --nodes 10.10.100.20 rollback` boots the previous version. Set `image.version` back as well, else the next apply upgrades the node again.
- **There are other pending changes:** apply them first with `terraform apply`. The script refuses to mix them into an upgrade.

## Without Terraform

The output `installer_images` has the exact image of each node if you want to upgrade one by hand:

```sh
talosctl --nodes 10.10.100.20 upgrade --image <IMAGE>
```

Terraform sees the new version on the next plan. Raise `image.version` too, else it goes back to the old one.
